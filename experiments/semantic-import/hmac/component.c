#include "ossl.h"
#include "component_abi.h"
#include <setjmp.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <limits.h>

/* Private native-only compatibility records. Never Indus objects/boxes/VALUEs.
 * Explicit lifetime separation:
 *   1. Permanent KCLASS records (fixed table, freed in hc_close).
 *   2. Synchronous KVIEW records (exist ONLY on hc_invoke's C stack).
 *   3. Call-scoped scratch records (KSTRING/KARRAY/KERROR, freed after readback
 *      and on entry to every hc_alloc/hc_invoke/hc_error_probe, never GC-swept).
 *   4. Object-owned KTYPED records (growable stable-address chunks with O(1)
 *      freelist reuse; reclaimed by precise GC mark/sweep and in hc_close). */
enum { KCLASS = 1, KSTRING, KVIEW, KTYPED, KARRAY, KERROR };
enum { TYPED_CHUNK_SIZE = 256, MAX_CLASSES = 16, MAX_CALL_SCRATCH = 256, INITIAL_GC_THRESHOLD = 256 };
#define TYPED_HANDLE_BIT (UINT64_C(1) << 63)

struct record {
    int kind, frozen, holder_defined, initialized, live;
    uint32_t chunk_id, slot_index, generation;
    VALUE klass, parent, holder, message, errors;
    char name[96];
    char *bytes;
    size_t length, capacity, count;
    VALUE items[64];
    const rb_data_type_t *type;
    void *payload;
    size_t mark_epoch;
    struct record *next;
};

struct typed_chunk {
    uint32_t chunk_id;
    struct record slots[TYPED_CHUNK_SIZE];
};

struct method { char name[32]; void (*fn)(void); int arity; };

struct arena {
    struct record classes[MAX_CLASSES];
    size_t class_count;
    struct typed_chunk **chunk_table;
    size_t chunk_count, chunk_cap;
    struct record *typed_free;
    size_t typed_live, gc_threshold;
    struct record *scratch;
    size_t scratch_count;
    struct method methods[9];
    size_t methods_count;
    VALUE hmac, hmac_error, digest, digest_error, string_class, frozen_error;
    VALUE (*allocator)(VALUE);
    struct record *views;
    size_t views_count;
    int protected, status, events;
    char refusal[256];
    VALUE exception;
    jmp_buf escape;
};

static struct arena *current;
static size_t opens, closes, typed_allocs, typed_frees, typed_swept, typed_peak, scratch_peak, nil_ivar_writes;
VALUE mOSSL, eOSSLError, rb_cObject, rb_eRuntimeError, dOSSL = Qfalse;

static _Noreturn void refuse(const char *s) {
    if (!current || !current->protected) abort();
    current->status = 2;
    snprintf(current->refusal, sizeof(current->refusal), "%s", s);
    longjmp(current->escape, 1);
}

static void *allocate(size_t n) {
    void *p = calloc(1, n ? n : 1);
    if (!p) abort();
    return p;
}

static VALUE val(struct record *r) { return (VALUE)(uintptr_t)r; }

static void free_scratch_list(struct arena *a) {
    struct record *r = a->scratch;
    while (r) {
        struct record *next = r->next;
        if (r->kind == KSTRING) free(r->bytes);
        free(r);
        r = next;
    }
    a->scratch = NULL;
    a->scratch_count = 0;
    a->exception = 0;
}

static struct record *alloc_class_node(void) {
    if (current->class_count == MAX_CLASSES) refuse("native class table exhausted");
    struct record *r = &current->classes[current->class_count++];
    memset(r, 0, sizeof(*r));
    r->kind = KCLASS;
    r->live = 1;
    return r;
}

static struct record *alloc_scratch_node(int kind) {
    if (current->scratch_count >= MAX_CALL_SCRATCH) refuse("native call scratch exhausted");
    struct record *r = allocate(sizeof(*r));
    r->kind = kind;
    r->live = 1;
    r->next = current->scratch;
    current->scratch = r;
    current->scratch_count++;
    if (current->scratch_count > scratch_peak) scratch_peak = current->scratch_count;
    return r;
}

static VALUE typed_handle(const struct record *r) {
    return (VALUE)(TYPED_HANDLE_BIT | ((uint64_t)(r->generation & 0x7FFFFFFFU) << 32) |
        ((uint64_t)(r->chunk_id & 0xFFFFFFU) << 8) | (uint64_t)(r->slot_index & 0xFFU));
}

static uint32_t next_generation(uint32_t gen) {
    gen = (gen + 1U) & 0x7FFFFFFFU;
    return gen ? gen : 1U;
}

static struct record *alloc_typed_node(void) {
    if (!current->typed_free) {
        if (current->chunk_count >= 0xFFFFFFU) refuse("native typed chunk table exhausted");
        if (current->chunk_count == current->chunk_cap) {
            size_t ncap = current->chunk_cap ? current->chunk_cap * 2 : 8;
            struct typed_chunk **table = realloc(current->chunk_table, ncap * sizeof(*table));
            if (!table) abort();
            current->chunk_table = table;
            current->chunk_cap = ncap;
        }
        uint32_t cid = (uint32_t)current->chunk_count;
        struct typed_chunk *chunk = allocate(sizeof(*chunk));
        chunk->chunk_id = cid;
        current->chunk_table[current->chunk_count++] = chunk;
        for (size_t i = TYPED_CHUNK_SIZE; i > 0; i--) {
            struct record *slot = &chunk->slots[i - 1];
            slot->chunk_id = cid;
            slot->slot_index = (uint32_t)(i - 1);
            slot->generation = 1U;
            slot->next = current->typed_free;
            current->typed_free = slot;
        }
    }
    struct record *r = current->typed_free;
    current->typed_free = r->next;
    uint32_t cid = r->chunk_id, idx = r->slot_index, gen = r->generation;
    memset(r, 0, sizeof(*r));
    r->chunk_id = cid;
    r->slot_index = idx;
    r->generation = gen;
    r->kind = KTYPED;
    r->live = 1;
    current->typed_live++;
    if (current->typed_live > typed_peak) typed_peak = current->typed_live;
    return r;
}

static struct record *find_typed(struct arena *a, VALUE v) {
    uint64_t h = (uint64_t)v;
    if ((h & TYPED_HANDLE_BIT) == 0) return NULL;
    uint32_t gen = (uint32_t)((h >> 32) & 0x7FFFFFFFU);
    uint32_t cid = (uint32_t)((h >> 8) & 0xFFFFFFU);
    uint32_t idx = (uint32_t)(h & 0xFFU);
    if (gen == 0 || cid >= a->chunk_count) return NULL;
    struct record *r = &a->chunk_table[cid]->slots[idx];
    return (r->live && r->generation == gen) ? r : NULL;
}

static struct record *get(VALUE v) {
    if (((uint64_t)v & TYPED_HANDLE_BIT) != 0) {
        struct record *typed = find_typed(current, v);
        if (typed) return typed;
        refuse("unknown native compatibility value");
    }
    if (current->views && current->views_count > 0) {
        uintptr_t addr = (uintptr_t)v;
        uintptr_t start = (uintptr_t)&current->views[0];
        uintptr_t end = (uintptr_t)&current->views[current->views_count];
        if (addr >= start && addr < end && ((addr - start) % sizeof(struct record)) == 0) {
            return (struct record *)addr;
        }
    }
    if (current->class_count > 0) {
        uintptr_t addr = (uintptr_t)v;
        uintptr_t start = (uintptr_t)&current->classes[0];
        uintptr_t end = (uintptr_t)&current->classes[current->class_count];
        if (addr >= start && addr < end && ((addr - start) % sizeof(struct record)) == 0) {
            return (struct record *)addr;
        }
    }
    for (struct record *r = current->scratch; r; r = r->next) {
        if (val(r) == v) return r;
    }
    refuse("unknown native compatibility value");
}

static struct record *kind(VALUE v, int k) {
    struct record *r = get(v);
    if (r->kind != k) refuse("native compatibility kind mismatch");
    return r;
}

static VALUE klass(const char *name, VALUE parent) {
    struct record *r = alloc_class_node();
    snprintf(r->name, sizeof(r->name), "%s", name);
    r->parent = parent;
    return val(r);
}

/* Ordered real Init inventory; any added/reordered/unknown event refuses. */
static void event(const char *actual) {
    static const char *expected[] = {
        "class:HMACError", "class:HMAC", "allocator", "initialize/2", "initialize_copy/1",
        "reset/0", "update/1", "alias:<</update", "digest/0", "hexdigest/0",
        "alias:inspect/hexdigest", "alias:to_s/hexdigest", "id:EVP_MD_holder"
    };
    if (current->events >= 13 || strcmp(expected[current->events++], actual)) {
        refuse("original HMAC Init inventory mismatch");
    }
}

VALUE rb_define_class_under(VALUE owner, const char *name, VALUE parent) {
    if (owner != mOSSL) refuse("unknown Init owner");
    char e[80];
    snprintf(e, sizeof(e), "class:%s", name);
    event(e);
    if (!strcmp(name, "HMACError") && parent == eOSSLError) return current->hmac_error = klass("OpenSSL::HMACError", parent);
    if (!strcmp(name, "HMAC") && parent == rb_cObject) return current->hmac = klass("OpenSSL::HMAC", parent);
    refuse("unknown Init class/superclass");
}

void rb_define_alloc_func(VALUE c, VALUE (*f)(VALUE)) {
    event("allocator");
    if (c != current->hmac || current->allocator) refuse("unknown native allocator");
    current->allocator = f;
}

void hc_define_method(VALUE c, const char *name, void (*fn)(void), int arity) {
    char e[80];
    snprintf(e, sizeof(e), "%s/%d", name, arity);
    event(e);
    if (c != current->hmac || arity < 0 || arity > 2 || current->methods_count == 9) refuse("unknown method registration");
    struct method *m = &current->methods[current->methods_count++];
    snprintf(m->name, sizeof(m->name), "%s", name);
    m->fn = fn;
    m->arity = arity;
}

void rb_define_alias(VALUE c, const char *name, const char *old) {
    char e[80];
    snprintf(e, sizeof(e), "alias:%s/%s", name, old);
    event(e);
    if (c != current->hmac || current->methods_count == 9) refuse("unknown alias owner");
    for (size_t i = 0; i < current->methods_count; i++) {
        if (!strcmp(current->methods[i].name, old)) {
            struct method m = current->methods[i];
            snprintf(m.name, sizeof(m.name), "%s", name);
            current->methods[current->methods_count++] = m;
            return;
        }
    }
    refuse("unknown alias target");
}

ID rb_intern_const(const char *name) {
    if (strcmp(name, "EVP_MD_holder")) refuse("unknown intern");
    event("id:EVP_MD_holder");
    return 1;
}

VALUE hc_wrap(VALUE c, const rb_data_type_t *t, void *p) {
    if (t->function.dmark || t->function.dcompact || t->parent) refuse("managed TypedData unsupported");
    if (!strcmp(t->wrap_struct_name, "OpenSSL/EVP_MD")) refuse("provider/native digest holder unsupported BEFORE fetch/up_ref");
    if (c != current->hmac || strcmp(t->wrap_struct_name, "OpenSSL/HMAC") || !t->function.dfree) refuse("unknown TypedData");
    struct record *r = alloc_typed_node();
    r->klass = c;
    r->type = t;
    r->payload = p;
    typed_allocs++;
    return typed_handle(r);
}

void *hc_data_get(VALUE v, const rb_data_type_t *t) {
    struct record *r = kind(v, KTYPED);
    if (r->type != t) refuse("TypedData descriptor mismatch");
    return r->payload;
}

void **hc_data_slot(VALUE v) { return &kind(v, KTYPED)->payload; }

VALUE hc_string_value(VALUE *v) {
    if (*v == Qnil || *v == Qtrue || *v == Qfalse) refuse("non-String coercion/reentry unsupported");
    struct record *r = get(*v);
    if (r->kind != KSTRING && r->kind != KVIEW) refuse("non-String coercion/reentry unsupported");
    return *v;
}

char *hc_string_ptr(VALUE v) { hc_string_value(&v); return get(v)->bytes; }
long hc_string_len(VALUE v) { hc_string_value(&v); return (long)get(v)->length; }
int hc_string_lenint(VALUE v) {
    long n = hc_string_len(v);
    if (n > INT_MAX) refuse("String length exceeds int");
    return (int)n;
}

const char *hc_string_cstr(VALUE *v) {
    hc_string_value(v);
    struct record *r = get(*v);
    if (memchr(r->bytes, 0, r->length)) refuse("StringValueCStr embedded NUL unsupported");
    /* Native scratch copy provides terminator WITHOUT reading past the readonly view. */
    return hc_string_ptr(rb_str_new(r->bytes, (long)r->length));
}

VALUE rb_str_new(const char *p, long n) {
    if (n < 0 || n > 1048576) refuse("native output capacity unsupported");
    struct record *r = alloc_scratch_node(KSTRING);
    r->klass = current->string_class;
    r->length = r->capacity = (size_t)n;
    r->bytes = allocate((size_t)n + 1);
    if (p) memcpy(r->bytes, p, (size_t)n);
    return val(r);
}

void rb_str_set_len(VALUE v, long n) {
    struct record *r = kind(v, KSTRING);
    if (n < 0 || (size_t)n > r->capacity) refuse("invalid output length");
    r->length = (size_t)n;
    r->bytes[n] = 0;
}

VALUE rb_str_cat_cstr(VALUE v, const char *s) {
    struct record *r = kind(v, KSTRING);
    size_t n = strlen(s), total = r->length + n;
    if (total > 1048576) refuse("native error string too large");
    char *p = allocate(total + 1);
    memcpy(p, r->bytes, r->length);
    memcpy(p + r->length, s, n + 1);
    free(r->bytes);
    r->bytes = p;
    r->length = r->capacity = total;
    return v;
}

VALUE rb_vsprintf(const char *fmt, va_list args) {
    char b[4096];
    if (!strcmp(fmt, "unsupported digest algorithm: %V")) {
        VALUE v = va_arg(args, VALUE);
        hc_string_value(&v);
        VALUE out = rb_str_new("unsupported digest algorithm: ", 30);
        struct record *r = get(v);
        VALUE copy = rb_str_new(r->bytes, (long)r->length);
        return rb_str_cat_cstr(out, hc_string_ptr(copy));
    }
    /* Closed original helper formats only; unknown format/API refuses. */
    if (strchr(fmt, '%') && strcmp(fmt, "error:%08lX:%s:%s:%s") && strcmp(fmt, " (%s)")) {
        refuse("unknown error formatting obligation");
    }
    int n = vsnprintf(b, sizeof(b), fmt, args);
    if (n < 0 || n >= (int)sizeof(b)) refuse("error formatting overflow");
    return rb_str_new(b, n);
}

VALUE rb_sprintf(const char *fmt, ...) {
    va_list a;
    va_start(a, fmt);
    VALUE v = rb_vsprintf(fmt, a);
    va_end(a);
    return v;
}

VALUE rb_str_catf(VALUE v, const char *fmt, ...) {
    va_list a;
    va_start(a, fmt);
    VALUE s = rb_vsprintf(fmt, a);
    va_end(a);
    return rb_str_cat_cstr(v, hc_string_ptr(s));
}

VALUE rb_ary_new(void) { return val(alloc_scratch_node(KARRAY)); }

VALUE rb_ary_push(VALUE a, VALUE v) {
    struct record *r = kind(a, KARRAY);
    kind(v, KSTRING);
    if (r->count == 64) refuse("native error queue limit");
    r->items[r->count++] = v;
    return a;
}

VALUE rb_exc_new_str(VALUE c, VALUE s) {
    kind(c, KCLASS);
    kind(s, KSTRING);
    struct record *r = alloc_scratch_node(KERROR);
    r->klass = c;
    r->message = s;
    return val(r);
}

_Noreturn void rb_exc_raise(VALUE v) {
    kind(v, KERROR);
    current->exception = v;
    current->status = 1;
    longjmp(current->escape, 1);
}

VALUE rb_ivar_set(VALUE v, ID id, VALUE value) {
    struct record *r = get(v);
    if (r->kind == KTYPED && r->klass == current->hmac && id == 1) {
        if (value != Qnil) refuse("non-nil digest holder ownership unsupported");
        r->holder_defined = 1;
        r->holder = value;
        nil_ivar_writes++;
        return value;
    }
    if (r->kind == KERROR && id == 2) {
        kind(value, KARRAY);
        r->errors = value;
        return value;
    }
    refuse("unknown ivar obligation");
}

void rb_check_frozen(VALUE v) {
    struct record *r = kind(v, KTYPED);
    if (r->frozen) rb_exc_raise(rb_exc_new_str(current->frozen_error, rb_str_new("can't modify frozen OpenSSL::HMAC", 33)));
}

int rb_obj_is_kind_of(VALUE v, VALUE c) {
    if (c != current->digest) refuse("unknown kind_of class");
    struct record *r = get(v);
    VALUE k = r->klass;
    while (k) {
        if (k == c) return 1;
        k = kind(k, KCLASS)->parent;
    }
    return 0;
}

_Noreturn void rb_warn(const char *fmt, ...) { (void)fmt; refuse("debug warnings unsupported"); }

static void check(void *a) { if (!current || a != current) abort(); }

void *hc_open(void) {
    if (current || opens) abort();
    current = allocate(sizeof(*current));
    current->gc_threshold = INITIAL_GC_THRESHOLD;
    opens++;
    current->protected = 1;
    if (setjmp(current->escape)) abort();
    rb_cObject = klass("Object", 0);
    VALUE standard = klass("StandardError", rb_cObject);
    rb_eRuntimeError = klass("RuntimeError", standard);
    eOSSLError = klass("OpenSSL::OpenSSLError", standard);
    mOSSL = klass("OpenSSL", rb_cObject);
    current->string_class = klass("String", rb_cObject);
    current->digest = klass("OpenSSL::Digest", rb_cObject);
    current->digest_error = klass("OpenSSL::Digest::DigestError", eOSSLError);
    current->frozen_error = klass("FrozenError", rb_eRuntimeError);
    hc_seed_helpers(current->digest, current->digest_error, 2);
    Init_ossl_hmac();
    if (current->events != 13 || current->methods_count != 9 || !current->allocator) refuse("incomplete original Init");
    current->protected = 0;
    return current;
}

VALUE hc_alloc(void *a) {
    check(a);
    free_scratch_list(current);
    current->status = 0;
    current->protected = 1;
    VALUE v = 0;
    if (!setjmp(current->escape)) v = current->allocator(current->hmac);
    current->protected = 0;
    return v;
}

static VALUE view(struct record *r, const char *p, size_t n) {
    if (!p) return Qnil;
    if (n > 1048576) refuse("input view too large");
    r->kind = KVIEW;
    r->klass = current->string_class;
    r->bytes = (char *)p;
    r->length = n;
    return val(r);
}

VALUE hc_invoke(void *a, size_t index, VALUE self, const char *p0, size_t n0, const char *p1, size_t n1, VALUE other) {
    check(a);
    free_scratch_list(current);
    current->status = 0;
    current->protected = 1;
    struct record views[2] = {0};
    current->views = views;
    current->views_count = 2;
    VALUE result = 0;
    if (!setjmp(current->escape)) {
        if (index >= current->methods_count) refuse("method index out of range");
        struct record *object = kind(self, KTYPED);
        struct method *m = &current->methods[index];
        int init = !strcmp(m->name, "initialize"), copy = !strcmp(m->name, "initialize_copy");
        if (!init && !copy && !object->initialized) refuse("component requires initialized HMAC");
        if (copy && !kind(other, KTYPED)->initialized) refuse("copy source must be initialized");
        if (init) object->initialized = 0; /* failed initialization is not admitted for later operations */
        VALUE x = view(&views[0], p0, n0), y = view(&views[1], p1, n1);
        if (copy) x = other;
        if (m->arity == 0) result = ((VALUE (*)(VALUE))m->fn)(self);
        else if (m->arity == 1) result = ((VALUE (*)(VALUE, VALUE))m->fn)(self, x);
        else result = ((VALUE (*)(VALUE, VALUE, VALUE))m->fn)(self, x, y);
        if (init || copy) object->initialized = 1;
    }
    current->views = NULL;
    current->views_count = 0;
    current->protected = 0;
    return result;
}

void hc_clear_scratch(void *a) {
    check(a);
    if (current->protected || current->views_count) abort();
    free_scratch_list(current);
}

void hc_gc_mark(void *a, void *self, size_t epoch) {
    if (!a || !self || a != current) return;
    struct record *r = find_typed((struct arena *)a, (VALUE)(uintptr_t)self);
    if (r) r->mark_epoch = epoch;
}

void hc_gc_sweep(void *a, size_t epoch) {
    if (!a || a != current) return;
    struct arena *ar = (struct arena *)a;
    if (ar->protected || ar->views_count) abort();
    for (size_t ci = 0; ci < ar->chunk_count; ci++) {
        struct typed_chunk *c = ar->chunk_table[ci];
        for (size_t i = 0; i < TYPED_CHUNK_SIZE; i++) {
            struct record *r = &c->slots[i];
            if (r->live && r->mark_epoch != epoch) {
                if (r->payload && r->type && r->type->function.dfree) {
                    r->type->function.dfree(r->payload);
                }
                r->payload = NULL;
                r->type = NULL;
                r->live = 0;
                r->initialized = 0;
                r->frozen = 0;
                r->holder_defined = 0;
                r->holder = 0;
                r->mark_epoch = 0;
                r->generation = next_generation(r->generation);
                r->next = ar->typed_free;
                ar->typed_free = r;
                typed_frees++;
                ar->typed_live--;
                typed_swept++;
            }
        }
    }
    size_t doubled = ar->typed_live * 2;
    ar->gc_threshold = doubled > INITIAL_GC_THRESHOLD ? doubled : INITIAL_GC_THRESHOLD;
}

size_t hc_needs_gc(void *a) {
    if (!a || a != current) return 0;
    return current->typed_live >= current->gc_threshold ? 1 : 0;
}

void hc_error_probe(void *a) {
    check(a);
    free_scratch_list(current);
    current->status = 0;
    current->protected = 1;
    if (!setjmp(current->escape)) {
        ERR_raise(ERR_LIB_EVP, 1);
        ossl_raise(current->hmac_error, "component error probe");
    }
    current->protected = 0;
}

size_t hc_status(void *a) { check(a); return (size_t)current->status; }
const char *hc_error(void *a) { check(a); return current->status == 2 ? current->refusal : current->exception ? hc_string_ptr(get(current->exception)->message) : ""; }
const char *hc_error_class(void *a) { check(a); return current->exception ? kind(get(current->exception)->klass, KCLASS)->name : "UnsupportedComponent"; }
size_t hc_error_count(void *a) { check(a); VALUE errors = current->exception ? get(current->exception)->errors : 0; return errors ? kind(errors, KARRAY)->count : 0; }
void *hc_error_item(void *a, size_t i) {
    check(a);
    VALUE errors = current->exception ? get(current->exception)->errors : 0;
    if (!errors) return NULL;
    struct record *r = kind(errors, KARRAY);
    return i < r->count ? (void *)(uintptr_t)r->items[i] : NULL;
}
const char *hc_error_at(void *a, size_t i) {
    check(a);
    VALUE errors = current->exception ? get(current->exception)->errors : 0;
    if (!errors) abort();
    struct record *r = kind(errors, KARRAY);
    if (i >= r->count) abort();
    return hc_string_ptr(r->items[i]);
}
size_t hc_error_queue_left(void) { return ERR_peek_error(); }
size_t hc_error_has_errors(void *a) { check(a); return current->exception && get(current->exception)->errors != 0; }
const char *hc_owner(void *a) { check(a); return kind(current->hmac, KCLASS)->name; }
size_t hc_method_token(void *a, size_t i) { check(a); if (i >= current->methods_count) abort(); return (size_t)current->methods[i].fn; }
size_t hc_method_count(void *a) { check(a); return current->methods_count; }
const char *hc_method_name(void *a, size_t i) { check(a); if (i >= current->methods_count) abort(); return current->methods[i].name; }
size_t hc_method_arity(void *a, size_t i) { check(a); if (i >= current->methods_count) abort(); return (size_t)current->methods[i].arity; }
size_t hc_length(void *a, VALUE v) { check(a); return kind(v, KSTRING)->length; }
size_t hc_byte(void *a, VALUE v, size_t i) { check(a); struct record *r = kind(v, KSTRING); if (i >= r->length) abort(); return (unsigned char)r->bytes[i]; }
void hc_freeze(void *a, VALUE v) { check(a); kind(v, KTYPED)->frozen = 1; }
size_t hc_holder_defined(void *a, VALUE v) { check(a); struct record *r = kind(v, KTYPED); return r->holder_defined && r->holder == Qnil; }

/* Component-only known-answer DRIVER: every computation uses the function
 * pointers captured by the real Init. No EVP algorithm/shortcut here. */
size_t hc_proof(void *a) {
    VALUE object = hc_alloc(a);
    if (!object || hc_status(a)) return 0;
    const char *data = "what do ya want for nothing?";
    hc_invoke(a, 0, object, "Jefe", 4, "SHA1", 4, 0);
    if (hc_status(a)) return 0;
    hc_invoke(a, 4, object, data, strlen(data), NULL, 0, 0);
    if (hc_status(a)) return 0;
    VALUE result = hc_invoke(a, 6, object, NULL, 0, NULL, 0, 0);
    if (hc_status(a)) return 0;
    return hc_holder_defined(a, object) && hc_length(a, result) == 40 &&
        !memcmp(hc_string_ptr(result), "effcdf6ae5eb2fa2d27416d5f184df9c259a7c79", 40);
}

void hc_close(void *a) {
    check(a);
    if (current->protected || current->views_count) abort();
    free_scratch_list(current);
    for (size_t ci = 0; ci < current->chunk_count; ci++) {
        struct typed_chunk *chunk = current->chunk_table[ci];
        for (size_t i = 0; i < TYPED_CHUNK_SIZE; i++) {
            struct record *r = &chunk->slots[i];
            if (r->live) {
                if (r->payload && r->type && r->type->function.dfree) {
                    r->type->function.dfree(r->payload);
                }
                r->payload = NULL;
                r->live = 0;
                typed_frees++;
                current->typed_live--;
            }
        }
        free(chunk);
    }
    free(current->chunk_table);
    free(current);
    current = NULL;
    closes++;
    fprintf(stderr,
        "hmac-component: opens=%zu closes=%zu typed_allocs=%zu typed_frees=%zu typed_swept=%zu typed_peak=%zu scratch_peak=%zu nil_ivar_writes=%zu\n",
        opens, closes, typed_allocs, typed_frees, typed_swept, typed_peak, scratch_peak, nil_ivar_writes);
}

/* Exact pointer(pointer) factory shape for an existing arena-class owner.
 * This is ABI adaptation only; does NOT install a VM class or Ruby wrapper. */
void *hc_arena_alloc(void *a) { VALUE v = hc_alloc(a); return hc_status(a) ? NULL : (void *)(uintptr_t)v; }
void *hc_arena_invoke(void *a, size_t slot, void *self, const char *p0, size_t n0, const char *p1, size_t n1, void *other) {
    return (void *)(uintptr_t)hc_invoke(a, slot, (VALUE)(uintptr_t)self, p0, n0, p1, n1, (VALUE)(uintptr_t)other);
}
const char *hc_crypto_version(void) { return OpenSSL_version(OPENSSL_VERSION); }
size_t hc_header_number(void) { return OPENSSL_VERSION_NUMBER; }
size_t hc_provider_number(void) { return OpenSSL_version_num(); }
void *hc_provider_identity(void) { return (void *)&OpenSSL_version_num; }
const char *hc_config_dir(void) { return OPENSSL_info(OPENSSL_INFO_CONFIG_DIR); }
size_t hc_live(void) { return typed_allocs - typed_frees; }
size_t hc_swept(void) { return typed_swept; }
size_t hc_typed_peak(void) { return typed_peak; }
size_t hc_scratch_count(void *a) { check(a); return current->scratch_count; }
size_t hc_scratch_peak(void) { return scratch_peak; }
size_t hc_opens(void) { return opens; }
size_t hc_closes(void) { return closes; }
