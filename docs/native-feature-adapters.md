# Explicit native-feature adapters

A native registry can associate an exact native-feature require with a Ruby
implementation compiled by Indus:

```ruby
registry.feature("vendor.so", path: "adapters/vendor.rb")
unit = Indus.compile("require 'vendor.so'", native: registry)
```

This is a compiler-owned implementation boundary, not a CRuby extension loader.
No dlopen/Init_* call, host eval, host require, subprocess execution fallback, or
empty successful replacement is performed by the loader. The adapter's actual
source enters the normal parser, namespace analysis, type inference, GC and code
generator. Its calls must have registered bindings and supported types.

## Contract

- Registration accepts an exact relative `.so` feature name and an existing
  adapter file. It cannot shadow a bare Ruby-library require or compiler builtin.
- The adapter's canonical path and source are snapshotted at registration and
  frozen. Later edits do not change that adapter's registered body.
- The canonical adapter file shares require-once identity with ordinary Ruby
  requires of that same file, including symlinks and feature aliases.
- Source metadata uses that canonical path. Relative dependencies resolve beside
  it and use the ordinary loader; nested registered native features use the same
  explicit registry. Dependencies are not themselves snapshotted unless registered.
- `require_relative` never resolves a native feature name through the registry.
- Missing bindings, missing dependencies and unsupported Ruby still refuse. The
  existing top-level static-expansion limitations remain: this does not implement
  runtime require, file isolation, exception/retry semantics, or a new interpreter.
- As with other native registration, the registry is trusted compiler input, not
  a sandbox or a certificate that the adapter implements a named library correctly.

The loader has no OpenSSL-specific policy. A real OpenSSL adapter must implement
its class identities, ancestry, allocation and initialization effects, supported
methods and error behavior, and explicitly refuse unavailable operations. Merely
registering the name or defining empty classes is not OpenSSL support.

## Executed evidence

`test/host/native_feature_test.rb` compiles an adapter and relative helper through
this path, performs a real native abs call in a module initializer, and executes
the generated result. It checks snapshotting, canonical identity, metadata,
missing dependencies, validation and sealing. Existing require tests remain.

`experiments/openssl-boundary/run_owned_store.rb` now loads its existing
experimental implementation from `run_owned_store_adapter.rb` through the
registered `indus_x509_store.so` feature. It still uses real libcrypto, hidden
native words, a closed callback, and run-owned cleanup. Its deliberately distinct
name is not registered as `openssl.so` and does not masquerade as that library.

No complete OpenSSL adapter is supplied by this change. The unchanged Rails load
therefore still refuses at the unregistered `openssl.so` boundary. The loader
handoff is implemented; OpenSSL class/bootstrap integration remains unfinished.
