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
