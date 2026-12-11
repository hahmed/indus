/* Experimental run-owned EVP state. No Ruby VALUE, callbacks or managed pointers. */
#include <openssl/evp.h>
#include <openssl/objects.h>
#include <openssl/err.h>
#include <openssl/opensslv.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>

struct digest_error { struct digest_error *next; char text[256]; };

struct digest_record {
    struct digest_record *next;
    EVP_MD_CTX *ctx;
    EVP_MD *holder;
    unsigned char output[EVP_MAX_MD_SIZE];
    int pending;
    char *reason;
    struct digest_error *errors;
    int error_oom;
};
struct digest_arena { struct digest_record *records; };

static void clear_errors(struct digest_record *record) {
    free(record->reason);
    record->reason = NULL;
    record->error_oom = 0;
    while (record->errors) {
        struct digest_error *next = record->errors->next;
        free(record->errors);
        record->errors = next;
    }
}
static void capture_errors(struct digest_record *record) {
    clear_errors(record);
    const char *data = NULL;
    int flags = 0;
    unsigned long code = ERR_peek_last_error_all(NULL, NULL, NULL, &data, &flags);
    if (code) {
        const char *reason = ERR_reason_error_string(code);
        if (!reason) reason = "(null)";
        size_t length = strlen(reason) + 1;
        if ((flags & ERR_TXT_STRING) && data) length += strlen(data) + 3;
        record->reason = malloc(length);
        if (!record->reason) record->error_oom = 1;
        if (record->reason) {
            strcpy(record->reason, reason);
            if ((flags & ERR_TXT_STRING) && data) {
                strcat(record->reason, " ("); strcat(record->reason, data); strcat(record->reason, ")");
            }
        }
    }
    struct digest_error **tail = &record->errors;
    while ((code = ERR_get_error()) != 0) {
        struct digest_error *error = calloc(1, sizeof(*error));
        if (!error) { record->error_oom = 1; continue; }
        ERR_error_string_n(code, error->text, sizeof(error->text));
        *tail = error; tail = &error->next;
    }
}
void *indus_digest_reason(void *pointer) {
    struct digest_record *record = pointer;
    if (!record) return (void *)"";
    return record->reason ? record->reason : (void *)"";
}
int indus_digest_error_count(void *pointer) {
    struct digest_record *record = pointer;
    if (!record || record->error_oom) return -1;
    int count = 0;
    for (struct digest_error *error = record->errors; error; error = error->next) ++count;
    return count;
}
void *indus_digest_error_at(void *pointer, int index) {
    struct digest_record *record = pointer;
    if (!record || index < 0) return NULL;
    struct digest_error *error = record->errors;
    while (error && index-- > 0) error = error->next;
    return error ? error->text : NULL;
}
size_t indus_digest_headers(void) { return OPENSSL_VERSION_NUMBER; }
size_t indus_digest_provider(void) { return OpenSSL_version_num(); }
void *indus_digest_arena_new(void) { return calloc(1, sizeof(struct digest_arena)); }
void indus_digest_arena_free(void *pointer) {
    struct digest_arena *arena = pointer;
    if (!arena) return;
    struct digest_record *record = arena->records;
    while (record) {
        struct digest_record *next = record->next;
        clear_errors(record);
        EVP_MD_CTX_free(record->ctx);
        EVP_MD_free(record->holder);
        OPENSSL_cleanse(record->output, sizeof(record->output));
        free(record);
        record = next;
    }
    free(arena);
}
void *indus_digest_record_new(void *pointer) {
    struct digest_arena *arena = pointer;
    if (!arena) return NULL;
    struct digest_record *record = calloc(1, sizeof(*record));
    if (!record) return NULL;
    record->next = arena->records;
    arena->records = record;
    return record;
}
/* Same lookup order as ossl_evp_md_fetch for an exact String argument. */
int indus_digest_initialize(void *pointer, const char *name) {
    struct digest_record *record = pointer;
    if (!record || !name) return -1;
    const EVP_MD *md = EVP_get_digestbyname(name);
    EVP_MD *holder = NULL;
    if (!md) {
        ASN1_OBJECT *oid = OBJ_txt2obj(name, 0);
        md = EVP_get_digestbyobj(oid);
        ASN1_OBJECT_free(oid);
    }
    if (!md) {
        ERR_clear_error();
        holder = EVP_MD_fetch(NULL, name, NULL);
        md = holder;
    }
    if (!md) { capture_errors(record); return -1; }
    EVP_MD_CTX *ctx = record->ctx ? record->ctx : EVP_MD_CTX_new();
    if (!ctx) { EVP_MD_free(holder); capture_errors(record); return -2; }
    if (!EVP_DigestInit_ex(ctx, md, NULL)) {
        if (ctx != record->ctx) EVP_MD_CTX_free(ctx);
        EVP_MD_free(holder);
        capture_errors(record);
        return 0;
    }
    record->ctx = ctx;
    EVP_MD_free(record->holder);
    record->holder = holder;
    record->pending = 0;
    return 1;
}
int indus_digest_update(void *pointer, const void *bytes, size_t length) {
    struct digest_record *record = pointer;
    if (!record || !record->ctx || !EVP_MD_CTX_get0_md(record->ctx)) return -1;
    int status = EVP_DigestUpdate(record->ctx, bytes, length);
    if (!status) capture_errors(record);
    return status;
}
int indus_digest_reset(void *pointer) {
    struct digest_record *record = pointer;
    if (!record || !record->ctx || !EVP_MD_CTX_get0_md(record->ctx)) return -1;
    int status = EVP_DigestInit_ex(record->ctx, EVP_MD_CTX_get0_md(record->ctx), NULL);
    if (status != 1) capture_errors(record);
    return status;
}
int indus_digest_size(void *pointer) {
    struct digest_record *record = pointer;
    if (!record || !record->ctx || !EVP_MD_CTX_get0_md(record->ctx)) return -1;
    return EVP_MD_CTX_get_size(record->ctx);
}
int indus_digest_block_size(void *pointer) {
    struct digest_record *record = pointer;
    if (!record || !record->ctx || !EVP_MD_CTX_get0_md(record->ctx)) return -1;
    return EVP_MD_CTX_get_block_size(record->ctx);
}
void *indus_digest_name(void *pointer) {
    struct digest_record *record = pointer;
    if (!record || !record->ctx) return NULL;
    const EVP_MD *md = EVP_MD_CTX_get0_md(record->ctx);
    return md ? (void *)EVP_MD_get0_name(md) : NULL;
}
void *indus_digest_finish(void *pointer) {
    struct digest_record *record = pointer;
    if (!record || !record->ctx || !EVP_MD_CTX_get0_md(record->ctx) || record->pending) return NULL;
    int size = EVP_MD_CTX_get_size(record->ctx);
    if (size < 0 || size > EVP_MAX_MD_SIZE) return NULL;
    if (!EVP_DigestFinal_ex(record->ctx, record->output, NULL)) { capture_errors(record); return NULL; }
    record->pending = 1;
    return record->output;
}
void indus_digest_clear(void *pointer) {
    struct digest_record *record = pointer;
    if (!record) return;
    OPENSSL_cleanse(record->output, sizeof(record->output));
    record->pending = 0;
}
