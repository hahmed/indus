# Native handles in constant-rooted owners

A retained certificate store does not, by itself, justify a second collector or
native-object box. An ordinary typed object's integer field holds its opaque
native address; a module constant roots the managed owner in the existing GC.
The address is not a managed reference and must not be scanned or relocated.

The first owner test exposed an unrelated but blocking code-generation error:
raw byte stores materialized a constant byte in x10, an allocated register. When
the destination pointer occupied x10, writing 123 changed the pointer to 123
before the store. Materializing base/index/value independently in reserved
scratch registers repairs the store. Load encoding is unchanged.

## Evidence

- `test/host/byte_scratch_test.rb` checks the emitted instructions with an
  allocated x10 base and with independently spilled base/index/value operands.
- `test/host/native_resource_test.rb` retains a typed native-buffer owner through
  a module constant over 30 explicit collections. A native fixture checks that
  it remains allocated, is released afterward, and is not released twice when
  explicit close is repeated. Runs both normally and with a 2 MB semispace.
- `ruby experiments/openssl-boundary/rooted_store.rb /path/to/libcrypto` allocates
  a real X509 store, configures default trust paths, retains its typed owner
  through a constant, and checks its borrowed verification parameters after
  30 collections. The borrowed pointer is never freed separately. Store cleanup
  executes in generated code through explicit ensure, with an idempotent guard.

## Initialization failures

`test/host/native_resource_test.rb` also injects allocation failure, failure after
allocation inside a constructor, and failure in the caller after construction.
The constructor rescues, releases its acquired handle, and reraises the original
exception. The caller's ensure protects only successful construction. Native
fixture counters verify zero live allocations and zero invalid releases for all
three failures and the successful case, including collections during setup.

`ruby experiments/openssl-boundary/constructor_failure.rb /path/to/libcrypto`
exercises a real failed X509 certificate-file load. The proof captures and drains
the native error queue before cleanup, calls X509_STORE_free during constructor
unwinding, preserves the Ruby exception, and checks one release via a compiled
proof counter. The counter is instrumentation, not a native leak detector.

These are explicit constructor/caller protocols, not an automatic lifetime
facility. They do not cover arbitrary failures between top-level initializers.

## Remaining boundary

This is not Ruby OpenSSL compatibility, certificate verification, Rails execution,
or automatic resource finalization. The proof deliberately uses its own owner
class rather than inventing OpenSSL classes or advertising missing methods.

Explicit ensure protects only its entered scope. Constructor failure and failure
in other top-level initializers before entering that scope require their own
cleanup protocol. Unreachable non-rooted owners also need a real lifetime policy;
this proof does not establish one. Do not add a fake public close method to the
OpenSSL wrapper to evade those requirements.

A separate source-order probe found constant constructors running before a
preceding top-level puts. This is now repaired: namespace declarations remain
indexed early, but their initializer actions execute at their source positions.
`test/programs/constant_initializer_order.rb` compares ordering with CRuby across
module/class constants, nested namespaces, reopenings, and an inherited hook.
This does not establish complete dynamic class-body execution compatibility.

The immediate finding is that the existing field representation and collector
can retain a native-backed root. A native allocation ledger or new GC mechanism
has not earned its complexity. The opt-in [run-owned root protocol](native-run-roots.md)
now supplies a generated cleanup boundary around initialization and execution.
Connecting actual wrapper class initialization remains separate work; the
application is unchanged.
