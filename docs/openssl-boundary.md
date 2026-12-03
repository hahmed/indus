# Rails OpenSSL boundary: evidence and proposed first slice

## Scope and reproduced evidence

Compiler baseline `6156db0`; Rails source `4658033fa3b3` (8.2.0.alpha),
reference Ruby 4.0.9 arm64 Darwin, ruby-openssl 4.0.0, runtime OpenSSL 3.5.5.
The unchanged compile-only Rails probe refuses with this chain:

```
rails.rb -> application.rb -> key_generator.rb -> openssl.rb -> openssl.so
```

This is source discovery, not compiled Rails execution. No application initialization,
service access, compiler implementation, or application modification was performed.

`experiments/openssl-boundary/trace.rb` runs the actual `require "rails"` under
the reference interpreter, without replacing any methods. Observed calls:

- `OpenSSL::Marshal.included`: 10 (Ruby wrapper composition).
- `OpenSSL::X509::Store#initialize`: 1.
- `OpenSSL::X509::Store#set_default_paths`: 1.
- No observed digest, HMAC, PBKDF2, cipher, or TLS connection calls.

TracePoint does not enumerate C-internal initialization, constant reads, or allocations.
An absent call in this trace is not proof of unreachability under application boot or a
request. Loading all bundled gems is not equivalent to requiring Rails.

## Inventory: distinguish load time from runtime

Source locations below are relative to the named upstream source tree, not host paths.

| Surface | Evidence | Reachability and required semantics |
|---|---|---|
| Native extension initialization | ruby-openssl `lib/openssl.rb:13` | Immediate. `Init_openssl` is a Ruby C-extension entry point, **not** a libcrypto API; it constructs Ruby classes/constants using CRuby VALUEs. Cannot load this extension into Indus as if it were a C library. |
| X509 store | ruby-openssl `lib/openssl/ssl.rb:74-75`; `ext/openssl/ossl_x509store.c:128,177,409` | Observed load-time allocation and default trust-path configuration. Needs real store lifetime and failures. Success configuring paths does not prove any certificate is trusted or verified. |
| Wrapper definitions/constants | ruby-openssl `lib/openssl.rb:15-24`, `lib/openssl/ssl.rb:24-75` | Immediate loading of BN, Cipher, Digest, HMAC, PKCS5, PKey, SSL, X509 wrappers. SSL options/version constants, classes, inheritance and method definitions are part of this boundary even without a TLS handshake. Must audit native initialization/constant surface before claiming drop-in require support. |
| Digest MD5/SHA1/SHA256 | Rails `activesupport/lib/active_support/digest.rb:10,22`; `core_ext/digest/uuid.rb:22-50`; `railties/lib/rails/application/configuration.rb:150,242-243` | Runtime and configuration-dependent. Class constants/subclass identity, `.new`, `.digest`, `.hexdigest`, instance digest length and incremental hashing for UUIDs. Digest names must be validated; unsupported/provider-disabled algorithms must fail, not substitute. |
| PBKDF2-HMAC | Rails `activesupport/lib/active_support/key_generator.rb:17-45` | Runtime key derivation. SHA1 default, configurable Digest subclass; binary secret/salt/output; iterations and requested length. Not invoked by the measured require. |
| HMAC | Rails `activesupport/lib/active_support/message_verifier.rb:356,364`; `actionpack/lib/action_controller/metal/request_forgery_protection.rb:822` | Signed messages and CSRF: digest name/object, binary digest and lowercase hex digest; metadata length. |
| Secure comparison | Rails `activesupport/lib/active_support/security_utils.rb:6-12`; ruby-openssl `ext/openssl/ossl.c:535` | Capability-selected constant-time equal-length comparison; unequal lengths raise at OpenSSL boundary (Rails checks lengths). Binary bytes, never ordinary short-circuit equality. |
| AES encryption | Rails `activesupport/lib/active_support/message_encryptor.rb:256,373`; `activerecord/lib/active_record/encryption/cipher/aes256_gcm.rb:20-99` | Conditional encrypted messages/records: constructor, encrypt/decrypt, key/IV lengths and setters, random IV, update/final, auth data/tag, authenticated-decrypt failure; deterministic record IV uses HMAC-SHA256. No plaintext may be accepted after tag failure. Full method/option audit remains before implementation. |
| Random bytes | Cipher random IV; secure-random provider selection depends on Ruby/platform | Real cryptographic entropy, checked failure, bounded lengths. Do not replace with compiler PRNG. Exact application path not yet traced. |
| TLS/PKey/X509 verification | Wrapper loaded; no connection observed | Separate larger boundary: sockets/nonblocking retry, hostname/chain verification, callbacks and key ownership. Not justified as first implementation slice. Network clients and third-party application gems require a separate request/configuration audit. |

This inventory covers the observed Rails load and identified Rails core consumers; it is
not a complete dynamic inventory of the application's routes, optional adapters, or gems.

## Native ABI and lifetime contract

Target the documented **libcrypto 3** C ABI, not ruby-openssl's ABI or internal struct
layouts. Validate headers, exported symbols and version for each supported deployment.
LP64 arm64 pointers/size_t are 64-bit, C int/unsigned int are 32-bit; output-length
pointers must use the declared width. AAPCS64/Darwin call conventions require correct
register arguments, stack alignment, callee-save preservation and stack-passed arguments
(a separate nine-argument fixture tests this; PBKDF2 has eight). Never infer argument ABI from Ruby integer representation.

Candidate APIs (proposed implementation mapping, not all exercised):

```
X509_STORE *X509_STORE_new(void);
int X509_STORE_set_default_paths(X509_STORE *);
void X509_STORE_free(X509_STORE *);
int EVP_Q_digest(OSSL_LIB_CTX *, const char *name, const char *properties,
                 const void *data, size_t length, unsigned char *out, size_t *out_length);
const EVP_MD *EVP_sha1(void);  // borrowed descriptor: do not free
int PKCS5_PBKDF2_HMAC(const char *pass, int passlen,
                     const unsigned char *salt, int saltlen, int iterations,
                     const EVP_MD *, int keylen, unsigned char *out);
int CRYPTO_memcmp(const void *, const void *, size_t);
```

For reusable digests use EVP_MD_fetch/free and EVP_MD_CTX_new/free plus
EVP_DigestInit_ex/Update/Final_ex and context copy when Ruby semantics require it.
A fetched descriptor is owned; a get0/legacy static descriptor is borrowed. HMAC can
use OpenSSL 3 EVP_MAC fetch/context/init/update/final/free; AES uses EVP_CIPHER and
EVP_CIPHER_CTX ownership, update/final and AEAD controls. RAND_bytes uses an int length;
RAND_bytes_ex uses size_t. Capture ERR_get_error/ERR_error_string_n before another
operation contaminates the error queue. Check each API's success convention: e.g.
memcmp returns zero for equality, digest/PBKDF2/store setup return one for success.
No swallowed errors or plausible zero/empty crypto results.

Indus has a moving collector. Native opaque handles must be non-GC pointer fields,
never scanned as managed object references. Keep their Ruby owner rooted; free exactly
once on all failure paths and release/cleanup paths. The default certificate store has
module/process lifetime. Defining finalizers is not sufficient without a supported
collector resource protocol. A scoped proof can use explicit ensure cleanup; production
wrappers need an agreed lifetime design. SSL_CTX cert-store setters have transfer/refcount
rules and require a separate audit before sharing the default store.

For a synchronous no-callback first slice, copy input bytes into nonmoving native
buffers, allocate native output and length buffers, call, then copy output into a newly
allocated managed String. Root managed inputs across allocations; never retain a raw
managed String address across collection. Explicit lengths preserve embedded NULs.
Check int narrowing and output bounds before calling. Clean sensitive native temporaries
before free; ordinary Ruby strings cannot honestly promise complete secret erasure.
No native callback into compiled Ruby or scheduler yield in this initial contract.

## Linking boundary

Inspection of the reference `openssl.bundle` showed only libSystem as a dynamic dependency:
its libcrypto is not an independently reusable dynamic dependency. Never resolve crypto
symbols by loading that extension or depending on CRuby's process image.

The isolated experiment instead opens an explicitly supplied libcrypto shared library.
Production must choose one coherent supported version/provider configuration, retain the
library while any function pointer/handle lives, and report missing libraries/symbols.
Do not record machine paths or silently search for an arbitrary incompatible library.

Indus in-process libc address injection is not a general foreign-call interface.
Standalone executables currently use syscall stubs rather than a general dynamic import
contract. A libcrypto integration therefore changes the external-runtime/linking premise
in README: explicitly opt in and document deployment, or design static linking separately.
An absolute host function address is never a relocatable standalone implementation.
Standalone Mach-O/ELF import support and cross-platform validation remain unimplemented.

## Smallest honest slice and proof result

First implement an explicitly bounded native-call/resource seam plus real one-shot
SHA256, PBKDF2-HMAC-SHA1/SHA256 and fixed-length compare, with known-answer, invalid-input,
provider-failure and GC-pressure checks. This earns a **crypto primitive milestone**, not
`require "openssl"` compatibility. X509 store allocation/default paths/free is a small
additional lifetime proof directly justified by the load trace. Do not strip wrapper
requires or hide SSL to claim Rails progress. The unchanged require needs the native
class/constant/wrapper audit above and genuine implementations or explicit refusals.

`experiments/openssl-boundary/native.rb LIBCRYPTO` is a runnable **host ABI proof**, not
compiled Indus or an interpreter-forwarding execution path. It does not require openssl.
Focused run passed:

- real X509 allocation/default paths/free;
- SHA256(`abc`) standard known answer and size_t output length;
- PBKDF2-HMAC-SHA1 RFC 6070 case 1 (eight-argument call);
- embedded-NUL equal/unequal CRYPTO_memcmp calls (not a timing measurement).

The proof uses native-owned buffers, checked returns and explicit store cleanup. It does
not prove Indus register allocation, moving-GC safety, standalone linking, provider-failure
handling, HMAC/AES behavior, or TLS. Next work needs approval before touching shared
compiler ABI/codegen/types/assembler infrastructure. No heavy gates or timings have run;
implementation commits require the normal gates in an allocated heavy-test slot.

## Opt-in compiled implementation checkpoint

`Indus.compile(source, native: registry)` now lowers `__native_call(:binding, ...)`
to an effectful native IR operation. Signatures support up to nine native int32,
size_t or pointer arguments, with those results or void (normalized to zero).
Operands must be exactly integer-typed raw words; managed references are rejected,
not coerced. The registry retains libraries through the compiled unit. Standalone
compilation and native calls in runtime method recompilation refuse explicitly.
This is an embedding API, not a source-level dynamic loader or OpenSSL wrapper.

Focused checks passed on arm64 Darwin:

- `test/host/native_signature_test.rb`: 3 tests, 19 assertions.
- `test/host/native_call_test.rb`: 2 tests, 9 assertions, including a separately
  compiled C test library with eight register arguments and a ninth stack argument,
  signed int32 results, and unsupported-mode/type/arity/block refusals.
- `experiments/openssl-boundary/compiled.rb LIBCRYPTO`: generated machine code
  performs SHA256/PBKDF2 known-answer checks and X509 setup/free, with native-owned
  input/output buffers, nested ensure cleanup, managed byte-by-byte copying,
  explicit GC around calls/copying, and a retained managed root (2 MB heap).

The C fixture is test-only; the Indus compilation path invokes no C compiler.
The compiled crypto proof does not use Fiddle to perform its crypto calls.
### Acceptance follow-up

The native acceptance candidate adds:

- Stack space is reserved before writing the ninth argument; no below-SP write
  relies on a platform red zone.
- `native_resource_test.rb`: injected failure at each of three allocations and
  a success path, with live-allocation and invalid/double-free accounting.
- Thirty collection rounds with native storage, managed roots and 30,000
  temporary strings under a 2 MB heap.
- Unused native calls retain effects; void results normalize to zero; zero,
  signed-maximum and all-one raw words survive size_t argument/result passing.
- The compiled crypto proof rejects unknown digest names and zero PBKDF2
  iterations, checks a second PBKDF2 vector, and cleanses native secret buffers
  before freeing them. This does not guarantee erasure of managed Ruby strings.

Full candidate checks: 708 programs and 156 benchmarks pass; fuzz seed 7874:
100 generated, 37 compared, zero differences. Matched-parent quick timings
(fib / binary_trees / tree_walker): 14.5 / 0.8 / 50.1 ms versus
14.5 / 0.8 / 50.5 ms. No regression exceeds 5%.

These results cover in-process arm64 Darwin, not Linux execution or standalone
imports. The native IR operands are unsafe raw words: integer typing does not
prove pointer ownership or validate an API's length/range rules. A size_t word
with all bits set is represented as -1 by Indus; wrappers must validate lengths
before calling, not interpret that as a supported huge allocation. The embedding
application must supply truthful signatures, native-owned buffers and correct
lifetimes. Callbacks, asynchronous retention and scheduler yields across native
calls are unsupported. Real OpenSSL wrappers, error-queue translation, provider
configuration and production resource lifetime remain separate work.
