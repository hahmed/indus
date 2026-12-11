# Source-derived Date initializer experiment

## Earned boundary

On arm64 Darwin, the 183 active effects from unchanged Date 3.5.1 C source execute
in source order using ordinary compiler SSA and narrowly sealed native leaves.
The original `date.rb` loads with unchanged `require 'date'`, matching CRuby output
on the default and 2 MB heaps. This includes real US-ASCII/frozen tables, precise
permanent value snapshots, constants, real allocator/method callback words and
runtime method activation/tombstone behavior. The callback bodies are **not invoked**.
Date/DateTime allocation and native instance computation remain explicitly unavailable.

Method registration preserves arity and effective visibility, including CRuby's
private `initialize`/`initialize_copy` C-API effects. All 147 method effects are
checked independently against CRuby. Unknown imports/effects, changed source,
headers, profiles, producers or sealed artifacts refuse; no seal waiver, fake
VALUE objects, managed-pointer retention, second collector or application fallback.

## Inputs

- Ruby **4.0.9**, installed Date **3.5.1** with original C source available for the
  independent reference check; JSON **3.2.0**, Prism **1.8.2**.
- arm64 Darwin Ruby headers (`arm64-darwin25`), Clang and the platform libSystem.
- The compiler changes and the owner's OpenSSL bootstrap from the same integration.
- `PUBLIC-FILES.json` lists only the source/test/vendor inputs for this Date handoff.
  Generated profiles, preprocessed files, binaries, logs and machine paths are outputs,
  **not repository inputs**. Keep them outside the selected source files.

Date C SHA256: `c924c97b67cbe87cb1d1f48197547bfd5d0ecc2007bab5788505908a6b744aa5`.
Effect model SHA256: `6a4f7559198c60f086f8c015e5978fde4c71ca2b97dd3bf25248a7628bc6c3b4`.
Original wrapper SHA256: `6026af9d09631b0c09df89d9607736e3fe23d6091d4fcb91934485c9417a2555`.
Original licenses are preserved in `vendor/COPYING` and `vendor/BSDL`.

## Rebuild, then execute

Use a fresh work directory and a checkout containing the shared compiler changes:

```sh
bash experiments/semantic-import/date-init/reproduce "$COMPILER_CHECKOUT" "$FRESH_WORK"
```

The script performs actual target preprocessing, source-table checks, separate native
preparation and both require gates. No native preparation happens in the compiled
application. Every command is bounded. On shared machines, coordinate the supplied
`INDUS_HEAVY_LOCK`/`INDUS_HEAVY_OWNER_PID` lease; the isolated default creates a local
lease. It does not install gems or mutate the compiler checkout. Timeouts are incomplete,
not passes. `runtime.json` alone is insufficient: the parent command must exit zero.

The source initializer includes explicit verification/GC probes; this is correctness
and admission evidence, **not a performance comparison**. No general dynamic require,
conditional-load rollback/retry, arbitrary C extension or Date instance claim follows.

## Compose with the owner's existing OpenSSL registry

Prepare the owner's pinned OpenSSL 3.5.5 profile/provider, Digest arena and original
HMAC component using their source-only producer instructions. Do not substitute a
system provider or reuse an artifact whose producer changed. Set the explicit inputs:

```sh
export INDUS_OPENSSL_PROFILE="$OPENSSL_PROFILE"
export INDUS_LIBCRYPTO="$PINNED_PROVIDER"
export INDUS_LIBSSL="$PINNED_PROVIDER"
export INDUS_DIGEST_ARENA="$DIGEST_ARENA"
export INDUS_HMAC_COMPONENT="$HMAC_COMPONENT"
# Under one owned, bounded execution lease:
timeout -k 2 45 ruby experiments/semantic-import/date-init/rails_run.rb \
  "$COMPILER_CHECKOUT" "$FRESH_WORK/scalar" "$FRESH_WORK/native" \
  "$FRESH_WORK/plain" "$FRESH_RAILS_OUTPUT"
```

The driver installs Date into a supplied registry and passes that **same registry**
to `OpenSSLBootstrap.run(registry:, arguments: ['rails'])`. It preserves the existing
OpenSSL/Digest/HMAC generators and provider checks. It activates (does not execute
under host Ruby) the Rails **8.1.4** dependency closure before compiler expansion.
No public application-call spelling interception, replacement algorithm or parallel
adapter is used. The owner runner may generate its ordinary bootstrap adapter files;
those generated files are not included in this handoff.

### Actual final frontier (not a prediction)

With Rails/railties/ActiveSupport 8.1.4 and concurrent-ruby 1.3.8, the composed compiler
run exits 1 during require expansion:

```text
rails -> … -> time_zone -> tzinfo -> string_deduper -> concurrent
      -> configuration -> utility/processor_counter -> require 'etc'
require 'etc': no Ruby source found; native extensions are not supported
```

`processor_counter.rb:1` requires Etc; its CPU-count method calls
`Etc.nprocessors` at line 55. `probes/rails_etc_frontier.rb` is the literal reducer.
CRuby supplies a positive Integer CPU count; no captured count or stub is admitted.
This failure precedes IR generation and VM execution, so it is **not Rails loaded**
or a composed runtime-cleanup proof. The Date-only earned gates remain distinct.
Scope stops here; no Etc implementation is part of this handoff.

Before landing, the coordinator must run the repository's required correctness,
fuzz and timing gates. Merge/push and the requested all-benchmark campaign belong
to the coordinator; this experiment does not waive those gates.
