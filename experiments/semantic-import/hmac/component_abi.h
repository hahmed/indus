/* Restricted LP64 C component ABI. Tokens are native-owned, NOT Ruby VALUE ABI.
 * This header is shared with a consumer; no compiler/core implementation here. */
#ifndef HMAC_COMPONENT_ABI_H
#define HMAC_COMPONENT_ABI_H
#include <stddef.h>
#include <stdint.h>
void *hc_open(void);
void hc_close(void *arena);
void *hc_arena_alloc(void *arena);
void *hc_arena_invoke(void *arena,size_t slot,void *self,const char *p0,size_t n0,const char *p1,size_t n1,void *other);
void hc_gc_mark(void *arena,void *self,size_t epoch);
void hc_gc_sweep(void *arena,size_t epoch);
size_t hc_needs_gc(void *arena);
void hc_clear_scratch(void *arena);
uintptr_t hc_alloc(void *arena);
uintptr_t hc_invoke(void *arena,size_t slot,uintptr_t self,const char *p0,size_t n0,const char *p1,size_t n1,uintptr_t other);
size_t hc_status(void *arena);
const char *hc_error(void *arena);
const char *hc_error_class(void *arena);
size_t hc_error_has_errors(void *arena);
size_t hc_error_count(void *arena);
/* NULL for absent array/out-of-bounds, preserving source exception/status. */
void *hc_error_item(void *arena,size_t index);
size_t hc_length(void *arena,uintptr_t native_string);
size_t hc_byte(void *arena,uintptr_t native_string,size_t index);
size_t hc_holder_defined(void *arena,uintptr_t self);
void hc_freeze(void *arena,uintptr_t self);
size_t hc_header_number(void);
size_t hc_provider_number(void);
void *hc_provider_identity(void);
const char *hc_config_dir(void);
const char *hc_crypto_version(void);
size_t hc_live(void);
size_t hc_swept(void);
size_t hc_typed_peak(void);
size_t hc_scratch_count(void *arena);
size_t hc_scratch_peak(void);
size_t hc_opens(void);
size_t hc_closes(void);
#endif
