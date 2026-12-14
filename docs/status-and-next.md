# Where Indus stands

Indus compiles Ruby directly to SSA and arm64, with a Ruby-written runtime and
precise garbage collection. The default compilation path still invokes no C
compiler, LLVM, assembler or linker. Explicit native embedding is a separate,
opt-in path that depends on prepared, registered libraries.

## What this landing establishes

- **Faster compilation.** Opcode membership and Prism reflection work are cached
  without caching mutable AST nodes. Matched measurements cover compilation and
  execution separately; see the validation section below.
- **Bounded native-resource lifetimes.** Opt-in native descriptors let the primary
  collector mark live handles and reclaim unreachable native resources. Original
  OpenSSL HMAC computation has sustained transport, reuse, alias and copy tests;
  this is not a claim of arbitrary extension, callback or threading support.
- **More ordinary Ruby semantics.** Ensure unwinding, retry, loop exits, shared
  locals, static `super`, inherited aliases, module attributes and local aliases
  have CRuby-oracle regressions. Unsupported observable module effects now refuse
  instead of silently disappearing.
- **Narrow, source-checked metaprogramming.** Reopened Class/Module macros, literal
  autoload and restricted `module_eval` support preserve source provenance and
  evaluation-order limits. Unchanged ActiveSupport aliasing code executes; this
  does not yet establish general ActiveSupport or Rails compatibility.
- **Pinned native initialization.** Date 3.6.0, Etc 1.4.6 and Zlib 3.2.3 have
  source-derived initializer effects and method inventories. Admission of a
  declaration does not admit its implementation or allocator.
- **Inline Date scalars.** Supported civil construction and year/month/day access
  use three inline words and original C leaf computation. This is not the full
  Date API or execution of all original Ruby-facing C methods.
- **A partial SQLite boundary.** Pinned SQLite 3.53.2 performs real queries,
  transactions and persistent storage, with cleanup and error/refusal tests.
  This is not full unchanged sqlite3-extension execution or require compatibility.

Unsupported legal inputs must explicitly refuse; they must not return a made-up,
rescuable Ruby exception. Native class metadata must not create fake ordinary
objects where a native payload is required.

## Validation

The landing was checked against CRuby 4.0.9 with Prism 1.8.2:

| Gate | Result |
| --- | --- |
| Program checks, default and 2 MB heaps | 806 passed, 0 failed |
| Benchmark checks, both heaps | 156 passed, 0 failed |
| Fuzz, 100 attempts, seed 1291 | 44 compared, 0 differences |
| Standalone executables | 78 passed, 0 failed, 0 skipped |
| General host suites | 67/67 passed: 266 Minitest runs, 2,169 assertions and 15 plain-script tests; no failures, skips or timeouts |
| SQLite boundary, explicit pinned provider | 8 runs, 59 assertions on each heap; no failures or skips |
| NativeArena | 15 runs, 62 assertions on each heap; no failures or skips |
| HMAC component lifetime, explicit pinned provider | 28,020 assertions; 7,003 allocations/releases, 7,002 swept |
| Generated original HMAC transport | 17 checks on each heap; 9 allocations/releases |
| Generated original HMAC lifetime | 11,000 operations on each heap; 6,005 allocations/releases, peak 256 live handles |
| Generated HMAC cleanup/error paths | Supported nested-ensure exception preserved; two unsupported-input cases fatally refuse with exact output and balanced cleanup |

The general host inventory excludes three separately reported native suites:
NativeArena, HMAC component lifetime and SQLite boundary. All 11 final native gate
steps passed, including preparation and the expected nonzero fatal-refusal exits.
The shell differential checker strips NUL bytes, so its
program/benchmark results are not a binary-byte-exact guarantee. Focused native
subprocess tests compare captured output and process status separately.

The Zlib experiment currently targets a sealed macOS/Homebrew header/provider
pair. That platform-specific experiment is distinct from ordinary standalone
Linux execution.

### Matched performance against the previous landing

Compared with `73d7a66`, compilation is **26.5–30.5% faster** across fib,
binary_trees and tree_walker, both heaps and reverse-order confirmation pairs.
These are end-to-end compilation measurements, not cross-language speed claims.

| Program | Default heap: compile baseline → landing | 2 MB heap: compile baseline → landing |
| --- | --- | --- |
| fib | 916.8 → 641.1 ms | 876.0 → 644.0 ms |
| binary_trees | 952.7 → 665.5 ms | 907.5 → 655.6 ms |
| tree_walker | 954.0 → 687.7 ms | 963.0 → 691.4 ms |

There was no reproducible runtime regression above 5%. Fib ranged from −3.1% to
+3.1%; tree_walker improved in the confirmation pairs. binary_trees is sub-ms
and tied in the reverse-order check: rounded 0.8/0.9 ms results are not evidence
of a stable percentage change. Generated code is deterministic, identical across
heaps, and 928 bytes larger for each of these programs.

`bench/quick` also passed: fib 14.5 ms, binary_trees 0.8 ms and tree_walker
49.3 ms for Indus. These short timings describe this measurement setup, not a
universal performance guarantee.

## Application frontier — not yet a compiled Rails request

The conventional Rails intermediate is pinned to Rails `4658033fa3b3`
(8.2.0.alpha). Its strict dependency audit resolves 459 source files with no
outside files. Rails and ActiveRecord require expansion completes before
ActionController reaches `stringio` through `rack/test/uploaded_file`.

**Require expansion is not Rails VM boot. There is no database-backed Rails or
Fizzy request running under Indus yet.**

The reference oracles do run real requests under CRuby: a conventional Rails
create/read endpoint, and unchanged Fizzy authenticated create/read requests with
SQL, authorization and persistence checks. They are the acceptance targets, not
compiler success evidence.

## Next decisive gates

1. **Execute framework declarations without copying framework protocols.** Add a
   small declaration-time Class/Module handle with correctly ordered callbacks,
   separate module-object ivars, exact source provenance and explicit escape
   refusal. First prove a simple `extended` callback, then execute unchanged
   pinned ActiveSupport Concern. Do not substitute a Concern-specific pass.
2. **Close the real SQLite application boundary.** Full loading still needs
   BasicObject/Delegator, WeakMap and fork-safety semantics. SQLite Blob requires
   real String-subclass identity and layout. `CAST(? AS BLOB)` proves SQL storage,
   not Blob parameter binding or Fizzy UUID compatibility.
3. **Earn StringIO computation, not just initialization.** The request path uses
   `new`, `read`, `rewind`, `write` and `string`. Its retained mutable String needs
   precise roots and correct alias, identity, encoding and close behavior across
   the native boundary. The current ownership/writeback proposal is source
   analysis, not an implemented or measured solution.
4. **Reach actual Rails boot and the first unchanged database-backed request.**
   Resolve the remaining Ruby and request-path native requirements using the
   pinned application's actual callers. JSON, StringScanner, BigDecimal, Psych,
   escaping, Time and randomness still need capability-specific evidence.
   Then pass the conventional Rails request oracle and finally the unchanged
   Fizzy request oracle.

No source rewriting of application algorithms, skipped initialization, CRuby
application fallback, fake objects or conservative scanning counts toward these
gates. The rule remains: correctness over explicit refusal over a wrong answer.
