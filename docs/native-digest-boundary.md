# Native Digest: state contract before class imports

An empty class named OpenSSL::Digest is not its initialization contract. The
OpenSSL 4.0.0 C extension (`ext/openssl/ossl_digest.c`, Init_ossl_digest) loads the
standard digest library and defines OpenSSL::Digest < Digest::Class.

Fresh CRuby 4.0.9 / OpenSSL gem 4.0.0 evidence:

- superclass: Digest::Class;
- ancestry: OpenSSL::Digest, Digest::Class, Digest::Instance, Object, Kernel,
  BasicObject;
- initialized SHA256 instance's visible instance_variables: [].

These are reference observations, not an implemented Indus native namespace.
The unchanged Ruby wrapper creates subclasses whose constructors invoke super,
so inventing an empty base could silently produce objects without native state.

## Source audit

The native digest implementation allocates an EVP_MD_CTX lazily and destroys it
with its native owner. Initialization selects an algorithm, initializes state,
and optionally consumes data. update mutates that state; finish finalizes it;
reset reinitializes it; initialize_copy copies the context.

Algorithm selection is not just EVP_MD_fetch(name): the actual wrapper accepts
Digest objects, retains/up-refs their descriptor where required, tries legacy
name lookup and OID lookup, and uses provider fetch as a fallback. Borrowed static
descriptors and owned fetched descriptors have different release obligations.
The C extension retains a descriptor holder in an internal non-@ ivar, not an
ordinary Ruby-visible instance variable. Reflecting internal pointer fields as
new visible @context/@algorithm ivars would be incompatible.

Digest::Class and Digest::Instance provide further inherited behavior. In
particular, reading a digest must not accidentally consume the original state.
Ruby coercion, frozen checks, errors, provider/OID behavior, copy semantics and
native ownership cannot be inferred from a list of class names.

## Executed native state proof

```
ruby experiments/openssl-boundary/digest_state.rb /path/to/libcrypto
INDUS_HEAP_MB=2 ruby experiments/openssl-boundary/digest_state.rb /path/to/libcrypto
```

The program executes in generated arm64 code and checks:

- an owned fetched SHA256 descriptor and two owned native contexts;
- incremental updates across a collection;
- a snapshot through EVP_MD_CTX_copy_ex and finalization of the copy;
- continued use of the untouched original after 20 pressured collections;
- binary input including NUL;
- reset and recomputation;
- an unavailable algorithm returning null and a populated/drained native error
  queue, rather than substitution of a supported algorithm;
- EVP_DigestFinal_ex's **unsigned int**, four-byte output length, with adjacent
  canaries. This differs from EVP_Q_digest's size_t output length.

The SHA256 results for abc and abc-NUL-d match a fresh pinned CRuby/OpenSSL
reference. Registered run-owned roots release contexts before the fetched
descriptor, then the nonmoving input/output buffer. No raw managed String
address crosses a native call.

## What this does not establish

This is a libcrypto state/ownership proof, not OpenSSL::Digest compatibility or
execution of the unchanged Digest Ruby wrapper. DigestStateProof is explicitly
a proof class, not an OpenSSL replacement. Its context and descriptor now use
explicit internal native-word slots (see native-word-slots.md). A separate Ruby
@context String is reflected normally without changing either native word.
Hidden storage alone does not make the proof a compatible native Ruby class.

The proof deliberately uses fixed run-owned contexts. It does not establish
unbounded per-object allocation/finalization, request-scoped reuse, or lifecycle
correctness for escaped Digest instances. Existing run roots cannot simply be
used for arbitrary Digest.new calls: a second live allocation for a root refuses.

Before exposing the real class surface, the bridge must preserve class identity
and ancestry, preserve internal-slot privacy throughout the actual adapter, provide
real method bodies or explicit refusals, and choose a proven lifetime for each
native allocation. Root-owned defaults and scoped or escaping instances are
separate cases. No new collector/ledger has been implemented by this proof.
Native execution evidence remains in-process arm64 Darwin only; Rails and
require "openssl" remain blocked by native extension initialization.
