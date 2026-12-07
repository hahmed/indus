# Opt-in run-owned native roots

The embedding API can declare a fixed native allocation owned by one execution
of a compiled unit:

```ruby
registry.root(:default_store, allocate: :store, release: :release_store)
```

The named allocator and destructor must already be registered native bindings.
The allocator returns a pointer, zero meaning no allocation; the destructor is
void(pointer). Both signatures retain the same owned Library. Root identifiers
are Symbols and registration seals with the rest of the registry.

Compiled code acquires the handle with a literal root identifier:

```ruby
address = __native_root_allocate(:default_store)
raise "allocation failed" if address == 0
```

Additional arguments follow the allocator's fixed signature and existing exact
integer/raw-word rules. Arguments evaluate before the duplicate-allocation check.
The returned address is **borrowed until the run ends**: callers must not free it,
retain it beyond the run, or transfer its ownership to another native API.

## Lifetime implementation

Each declared root has a private integer global slot, initialized to zero before
initializers execute. Allocation publishes the returned address immediately,
before control returns to the constructor. A second nonzero allocation for the
same root raises before invoking the allocator. A null result remains unowned.

The existing typed exception/ensure mechanism wraps the main initialization and
execution sequence, including class/module singleton-ivar initialization. On
normal completion or a Ruby exception, generated code releases nonzero slots
and clears them. No Ruby callback from generated native code, runtime allocation
ledger, object header, or additional collector is introduced.

Roots are released in **reverse registration order**, not dynamic allocation
order. Embedders must choose that order to respect destructor dependencies.
Each run has separate slots; repeated executions of a unit reacquire fresh roots.
Programs without registered roots get no additional cleanup frame or root slots.

## Limits and refusal

- This is an unsafe opt-in in-process embedding contract, not automatic object
  finalization or general Ruby OpenSSL compatibility. It is suitable for a fixed
  retained default store, not unbounded request-scoped native objects.
- One live allocation per declared root per run. No early-release/adoption API.
- A declared but unused root still occupies one zero-initialized slot.
- Early returns out of main and direct process-exit intrinsics refuse rather than
  silently bypass cleanup. Ordinary function returns remain supported.
- Native functions must not callback, yield, longjmp, or terminate the process.
  Signals, faults, forced termination, and native destructor failures are outside
  the guarantee, just as they are outside ordinary Ruby ensure guarantees.
- Native widths, borrowed/owned pointers, null checking, matching allocators and
  destructors, and native error capture remain the embedder's responsibility.
- This does not repair all class-body source ordering or execution-timed require.

## Evidence

Native execution evidence here is arm64 Darwin only; no new standalone or native
Linux claim is made.

`test/host/native_root_cleanup_test.rb` runs failing programs in subprocesses,
so an uncaught exception cannot kill the test runner. A C test-only destructor
writes an observable marker: it runs exactly once before uncaught-error exit,
including constructor failure before a constant receives its owner, later
constant-initializer failure, and duplicate allocation. Null/unallocated roots
produce no release marker. Unsafe exits/returns refuse before execution.

`test/host/native_resource_test.rb` additionally verifies zero live fixture
allocations and zero invalid releases after normal return, across repeated runs
of one compiled unit and an explicit moving collection.

```
ruby experiments/openssl-boundary/run_owned_store.rb /path/to/libcrypto
ruby experiments/openssl-boundary/run_owned_store.rb /path/to/libcrypto fail
```

The first runs real X509 store allocation/default paths/borrowed parameter checks
through 30 collections. The second intentionally exits with status 1 after a
later constant initializer raises. Native release ordering is observable in the
test fixture; the real X509 destructor is silent. Neither probe loads the Ruby
OpenSSL extension, advertises compatible classes, or executes Rails.
