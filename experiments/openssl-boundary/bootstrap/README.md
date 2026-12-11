# OpenSSL bootstrap experiment

This is an opt-in, in-process Indus experiment, **not OpenSSL compatibility**.
CRuby records metadata separately; it does not execute application operations for
Indus. `run.rb` compiles the original installed Ruby wrappers, with explicit
native feature adapters. Unsupported operations fail compilation when reachable.
No extension initializer is executed in CRuby on the application's behalf.

## Pinned reference and provider

Use Ruby 4.0.9 and openssl gem 4.0.0. Capture before running:

```sh
root="$HOME/.local/share/mise/installs/ruby/4.0.9"
export PATH="$root/bin:$PATH"
export GEM_HOME="$root/lib/ruby/gems/4.0.0" GEM_PATH="$root/lib/ruby/gems/4.0.0"
export INDUS_LOAD_PATH="$GEM_HOME/gems/openssl-4.0.0/lib:$root/lib/ruby/4.0.0"
mkdir -p build/openssl-bootstrap
timeout -k 2 30 ruby experiments/openssl-boundary/bootstrap/capture.rb \
  > build/openssl-bootstrap/profile.json
```

The reference installation observed here embeds OpenSSL 3.5.5 in the gem's
extension; its dynamic dependencies contain only libSystem. The default Homebrew
provider was actually 3.6.2. Do not use captured constants over that provider.
Every mode, including the distinctly named Store-only fixture, checks the native
version number before installing OpenSSL constants or performing initialization.
Socket metadata must also match the recording platform.

For this arm64 macOS experiment only, the reference installation's static
archives can be made into a local provider using an **explicit external build**:

```sh
timeout -k 2 90 clang -dynamiclib -Wl,-all_load \
  "$root/lib/libssl.a" "$root/lib/libcrypto.a" \
  -o build/openssl-bootstrap/libopenssl-reference.dylib
export INDUS_LIBCRYPTO="$PWD/build/openssl-bootstrap/libopenssl-reference.dylib"
export INDUS_LIBSSL="$INDUS_LIBCRYPTO"
INDUS_HEAP_MB=2 timeout -k 2 90 ruby experiments/openssl-boundary/bootstrap/run.rb store
timeout -k 2 90 ruby experiments/openssl-boundary/bootstrap/run.rb openssl
```

This does not mutate the installation or add a C toolchain to the production
compiler. It is not a general provider/artifact compatibility certificate.

## Boundary and observed scope

- Real `OPENSSL_init_ssl(0, NULL)`, Store allocation, default-path initialization,
  and cleanup use exported fixed-word C ABI functions.
- One run-owned Store and one closed passthrough verification callback; no Ruby
  callback reentry, arbitrary resource lifetime, native threads, or verification
  operation support.
- The Store fixture uses `indus_openssl_store.so`, not `openssl.so`. It checks
  initialization state, reflection, and default paths after 30 collections.
- `io/nonblock` loads its public method definitions once through the explicit
  extensionless alias. Descriptor operations are refused, not approximated.
- `io-wait` 0.4.0 has an empty `Init_wait`; the installed reference bundle's
  initializer is a single arm64 `ret`. The adapter loads this actual no-op
  initialization, not a replacement IO implementation. It defines no methods
  or constants. Wait operations belong to Ruby core and are not provided here.
  `io/wait` and `io/wait.so` share runtime require identity, including conditional
  loads. The reference also accepts `.bundle`; that alias is not supported by
  the current registry and explicitly refuses. Capture checks the pinned gem,
  unchanged IO declarations and reference alias return values.
- Socket's pinned namespace/constants/method inventory is installed through
  `socket.so`. Native allocation, native methods, and native method reflection
  remain unavailable. This inventory is not a functioning socket backend.
- Named private singleton methods on imported classes may load, but calls and
  reflection refuse until singleton visibility-aware dispatch is supported.
- Rust callees would require deliberate C-compatible exports and ownership/error
  contracts; Rust's native ABI is not assumed stable.

The compiler now defers unproved method-body operations as reachability-checked
execution refusals, without permitting their execution. Namespace/reflective receivers
remain distinguished from unresolved receivers; an unresolved `send` is never
assumed to be network transmission. Declaration effects, mutation hooks, and
runtime reflective calls remain checked. Singleton bodies are demand-lowered;
only proven-dead declaration branches are cut, with `=~` match effects retained.
The adapter also declares unavailable core pipe/warning operations and pinned
Errno types (allocation/operations unsupported), rather than substituting their
behaviour.

Observed: the pinned Store fixture succeeds on a 2 MB heap and the default 3.6.2
provider is rejected. The earlier non-settlement was monotonic copier IR growth,
not oscillating types: Bignum limbs were mistaken for exposed Array elements,
and copier source signatures lost their per-caller element types. Those rules
are corrected. Late helper discovery can also widen a settled String-index
receiver; its local binding now reopens for inference instead of retaining an
invalid String assumption. Other irreversible assumptions remain checked, and
unsupported dynamic slices refuse rather than use a single-key helper ABI.

Only syntactically empty native adapters can load under unknown guards without
moving initialization or declarations. Their require flags execute at the
original call sites; nonempty adapters remain subject to the existing checks.
The compiler reserves those private identity globals against application access.

Unchanged `require 'openssl'` now passes lowering, typing, required `io/wait`
loading and regex-capture slicing. The capture receiver was polluted by a
shared split helper's return widening. Proven fresh scalar-element arrays now
receive a caller-local representation conversion; unrelated split calls retain
String elements. No String type is forced, and unsupported dynamic slices still
refuse. Oracle tests cover call/declaration order, aliases across GC, capture
nil state, and negative/out-of-range String slices. Late nil indexing bindings
are reopened, tagged conversion helpers are discovered during typing, and
negative slice lengths return nil rather than a truncated String.

Unchanged `require 'openssl'` now **executes successfully**, uninstrumented,
on both the normal and 2 MB heaps, printing `OpenSSL 3.5.5 27 Jan 2026` with the
pinned reference provider selected for both libraries. Initialization and the
provider/header check remain executed. No wrapper source was edited.

The frozen version prefix makes the compatibility `merge!` branch false under
checked core dispatch; no Hash mutation implementation was substituted. Further
generic repairs separate the finalized globals extent from the heap, propagate
complete element types through partial identity hints, preserve trailing-comma
block destructuring, and correct its coarse Array parameter kinds. Seven
Hash/Array binding and origin/order programs pass plain and 2 MB (14 checks).
The literal String-array repetition/join freeze proof also clears IPAddr's
`(["%.4x"] * 8).join(':').freeze`, without permitting namespace freezing.

This is a require/initialization milestone, **not functional crypto or Rails
compatibility**. Native crypto bodies, standalone/resident layout validation,
and full correctness/benchmark/timing gates remain outstanding. Worklist
freshness and dormant-operand remapping have been integrated for validation;
local proof complexity is not an overall compiler performance claim.
