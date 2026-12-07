/* Test-only library: observable destruction after compiled bootstrap failures. */
#include <stdlib.h>
#include <unistd.h>

void *indus_root_alloc(size_t bytes) { return malloc(bytes); }
void *indus_root_null(size_t bytes) { (void)bytes; return NULL; }
void indus_root_release_second(void *pointer) {
  free(pointer);
  const char message[] = "second-release\n";
  (void)write(1, message, sizeof(message) - 1);
}
void indus_root_release(void *pointer) {
  free(pointer);
  const char message[] = "native-release\n";
  (void)write(1, message, sizeof(message) - 1);
}
