/* Test library only, never part of the compiler or user-program build path. */
#include <stdint.h>
#include <stddef.h>
int32_t indus_nine(int32_t a, size_t b, int32_t c, size_t d,
                   int32_t e, size_t f, int32_t g, size_t h, int32_t i) {
    return a + 2*b + 3*c + 4*d + 5*e + 6*f + 7*g + 8*h + 9*i;
}
int32_t indus_negative(void) { return -42; }

#include <stdlib.h>
static void *owned[32];
static int attempts, fail_at, live, invalid_frees, ticks;
void indus_reset(int32_t failure) {
    attempts = live = invalid_frees = ticks = 0;
    fail_at = failure;
    for (int i = 0; i < 32; ++i) owned[i] = NULL;
}
void *indus_alloc(size_t length) {
    if (++attempts == fail_at || length > 4096) return NULL;
    for (int i = 0; i < 32; ++i) {
        if (!owned[i]) {
            owned[i] = malloc(length ? length : 1);
            if (owned[i]) ++live;
            return owned[i];
        }
    }
    return NULL;
}
void indus_release(void *pointer) {
    for (int i = 0; i < 32; ++i) {
        if (pointer && owned[i] == pointer) {
            free(pointer); owned[i] = NULL; --live; return;
        }
    }
    ++invalid_frees;
}
int32_t indus_live(void) { return live; }
int32_t indus_invalid_frees(void) { return invalid_frees; }
void indus_tick(void) { ++ticks; }
int32_t indus_ticks(void) { return ticks; }
size_t indus_word(size_t word) { return word; }

/* Test-only arena: generation-tagged slots reclaimed by GC or root teardown. */
#define FIXTURE_SLOTS 64
struct fixture_slot { int live; uint32_t generation; size_t value; size_t mark_epoch; };
struct fixture_arena { struct fixture_slot slots[FIXTURE_SLOTS]; size_t threshold; };
static int arena_members, arena_releases, arena_swept, arena_peak, arena_stale_rejects;
static void *fixture_encode(uint32_t index, uint32_t gen) {
    return (void *)(uintptr_t)(((uint64_t)gen << 32) | (uint64_t)(index + 1U));
}
static struct fixture_slot *fixture_decode(struct fixture_arena *arena, void *handle) {
    if (!arena || !handle) return NULL;
    uint64_t h = (uint64_t)(uintptr_t)handle;
    uint32_t gen = (uint32_t)(h >> 32);
    uint32_t idx = (uint32_t)(h & 0xFFFFFFFFU);
    if (gen == 0 || idx == 0 || idx > FIXTURE_SLOTS) return NULL;
    struct fixture_slot *s = &arena->slots[idx - 1U];
    if (!s->live || s->generation != gen) { ++arena_stale_rejects; return NULL; }
    return s;
}
static struct fixture_arena *active_fixture_arena;
void *indus_arena_new(void) {
    arena_members = arena_releases = arena_swept = arena_peak = arena_stale_rejects = 0;
    struct fixture_arena *arena = calloc(1, sizeof(struct fixture_arena));
    if (arena) {
        arena->threshold = 16;
        for (int i = 0; i < FIXTURE_SLOTS; ++i) arena->slots[i].generation = 1U;
    }
    active_fixture_arena = arena;
    return arena;
}
void *indus_arena_member(void *pointer) {
    struct fixture_arena *arena = pointer;
    if (!arena) return NULL;
    for (uint32_t i = 0; i < FIXTURE_SLOTS; ++i) {
        if (!arena->slots[i].live) {
            arena->slots[i].live = 1;
            arena->slots[i].value = 0;
            arena->slots[i].mark_epoch = 0;
            ++arena_members;
            if (arena_members > arena_peak) arena_peak = arena_members;
            return fixture_encode(i, arena->slots[i].generation);
        }
    }
    return NULL;
}
size_t indus_arena_pressure(void *pointer) {
    struct fixture_arena *arena = pointer;
    if (!arena) return 0;
    return (size_t)arena_members >= arena->threshold ? 1 : 0;
}
void indus_arena_mark(void *pointer, void *handle, size_t epoch) {
    struct fixture_slot *s = fixture_decode(pointer, handle);
    if (s) s->mark_epoch = epoch;
}
void indus_arena_sweep(void *pointer, size_t epoch) {
    struct fixture_arena *arena = pointer;
    if (!arena) return;
    for (uint32_t i = 0; i < FIXTURE_SLOTS; ++i) {
        struct fixture_slot *s = &arena->slots[i];
        if (s->live && s->mark_epoch != epoch) {
            s->live = 0;
            s->value = 0;
            s->mark_epoch = 0;
            s->generation = (s->generation + 1U) ? (s->generation + 1U) : 1U;
            --arena_members;
            ++arena_swept;
        }
    }
    size_t doubled = (size_t)arena_members * 2;
    arena->threshold = doubled > 16 ? doubled : 16;
}
void *indus_null_member(void *pointer) { (void)pointer; return NULL; }
void indus_arena_free(void *pointer) {
    struct fixture_arena *arena = pointer;
    if (!arena) return;
    for (uint32_t i = 0; i < FIXTURE_SLOTS; ++i) {
        if (arena->slots[i].live) {
            arena->slots[i].live = 0;
            --arena_members;
        }
    }
    if (active_fixture_arena == arena) active_fixture_arena = NULL;
    free(arena);
    ++arena_releases;
}
void indus_member_set(void *pointer, size_t value) {
    struct fixture_slot *s = fixture_decode(active_fixture_arena, pointer);
    if (s) s->value = value;
}
size_t indus_member_get(void *pointer) {
    struct fixture_slot *s = fixture_decode(active_fixture_arena, pointer);
    return s ? s->value : (size_t)-1;
}
int32_t indus_arena_members(void) { return arena_members; }
int32_t indus_arena_releases(void) { return arena_releases; }
int32_t indus_arena_swept(void) { return arena_swept; }
int32_t indus_arena_peak(void) { return arena_peak; }
int32_t indus_arena_stale_rejects(void) { return arena_stale_rejects; }
