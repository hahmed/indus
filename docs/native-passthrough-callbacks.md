# Closed native passthrough callbacks

The default X509 Store initializer installs a verification callback. Omitting
that installation is not an implementation of the initializer.

`Native::Registry#passthrough` declares a deliberately small C-ABI leaf:

```ruby
registry.passthrough(:verify, arguments: [:int32, :pointer], result: :int32)
```

Generated code obtains its address with `__native_callback(:verify)`. The leaf
returns one unchanged argument (argument zero by default). Up to eight fixed
integer/pointer/size_t arguments are accepted; the return type must exactly match
the selected argument's type. Floats, variadics, stack arguments, Ruby bodies,
closures, captures, allocation, exceptions and Ruby re-entry are not supported.

The emitted arm64 entry is only a register move, when required, followed by
return. It has no frame, global-base dependency or GC activity and does not
modify callee-saved registers. It therefore does not assume the C library keeps
the compiler's global base in its working registers while invoking a callback.
The C caller interprets an int32 result through its low 32 bits; pointers and
size_t retain the full word.

This is an unsafe explicit native primitive, not a general Ruby callback bridge.
Its code address is valid only while its compiled unit remains mapped. A caller
must not retain or invoke it after unit teardown. The Store experiment installs
it only on a run-owned store released before teardown. No foreign-thread or
asynchronous execution contract is established. Callback units larger than
1 MiB (code plus data) refuse before execution, conservatively keeping every
callback address within the existing ADR instruction's reach.

`test/host/native_callback_test.rb` invokes actual generated entries from a C
fixture, checking zero, one, negative int32, and the eighth full-width argument
across collection. The C compiler is a test-fixture dependency, not part of the
compiled user program's path.

`run_owned_store.rb` now installs the native function, checks its address through
X509_STORE_get_verify_cb, hides the native handle, initializes the four visible
Ruby status/callback ivars, and returns nil from successful default-path setup.
Its leaf covers only the default nil-callback behavior. It does not implement
arbitrary StoreContext callback overrides, Ruby verification callbacks, or
OpenSSL's CRuby VALUE/ex-data representation. It remains a named proof object,
not a public OpenSSL::X509::Store implementation.

The unchanged Rails compile probe still refuses at require 'openssl.so'. This
component is necessary Store-initialization machinery, not a claim that the
native feature loader, complete OpenSSL bootstrap, or Rails boot now works.
