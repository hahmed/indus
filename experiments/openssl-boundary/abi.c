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

/* Test-only arena: members are C-owned until exactly one root teardown. */
struct fixture_member { struct fixture_member *next; size_t value; };
struct fixture_arena { struct fixture_member *members; };
static int arena_members, arena_releases;
void *indus_arena_new(void) {
    arena_members = arena_releases = 0;
    return calloc(1, sizeof(struct fixture_arena));
}
void *indus_arena_member(void *pointer) {
    struct fixture_arena *arena = pointer;
    if (!arena) return NULL;
    struct fixture_member *member = calloc(1, sizeof(*member));
    if (!member) return NULL;
    member->next = arena->members;
    arena->members = member;
    ++arena_members;
    return member;
}
void *indus_null_member(void *pointer) { (void)pointer; return NULL; }
void indus_arena_free(void *pointer) {
    struct fixture_arena *arena = pointer;
    if (!arena) return;
    while (arena->members) {
        struct fixture_member *member = arena->members;
        arena->members = member->next;
        free(member);
        --arena_members;
    }
    free(arena);
    ++arena_releases;
}
void indus_member_set(void *pointer, size_t value) { ((struct fixture_member *)pointer)->value = value; }
size_t indus_member_get(void *pointer) { return ((struct fixture_member *)pointer)->value; }
int32_t indus_arena_members(void) { return arena_members; }
int32_t indus_arena_releases(void) { return arena_releases; }
