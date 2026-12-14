# Rack 3.2.7 Generated-Execution Request Acceptance Harness

This harness proves in-process Rack 3 request execution (`app.call(env) -> [status, headers, body]`)
using actual pinned **Rack 3.2.7** source and an ordinary unchanged example Rack application,
compiled and executed natively by Indus without fallback and compared byte-for-byte against
CRuby 4.0.9 (plain and `INDUS_HEAP_MB=2`).

## Scope & Honest Limits
- **Proven**: Generated arm64 execution of a Rack 3 `app.call(env)` middleware + application stack
  loading actual unchanged `rack-3.2.7` files (`rack/version.rb`, `rack/constants.rb`,
  `rack/bad_request.rb`, `rack/null_logger.rb`, `rack/mime.rb`), preserving HTTP status, lowercase
  Rack 3 headers, array and streaming bodies (`each` + `close` in `ensure`, including on mid-stream
  iteration errors), Rack 3 request `env` (omitting `CONTENT_TYPE`/`CONTENT_LENGTH` when no request
  entity is present) and post-call restoration (`SCRIPT_NAME`/`PATH_INFO`/`rack.logger`),
  `rack.input` reads, `rack.errors` capture, and unhandled exception propagation.
- **Not proven**:
  - Rails/Fizzy boot, authentication, CSRF, or database execution (see `docs/fizzy-request-oracle.md`).
    The synthetic `302`/`401`/`422` status responses in `example_app.rb` are standalone Rack fixture
    routes modeling the `app.call(env)` shape only, completely separate from the real Rails/Fizzy oracle.
  - TCP/HTTP3 network serving.
  - Full `rack-3.2.7` compatibility (`Rack::Request`, `Rack::Response`, `Rack::Headers`, `Rack::URLMap`,
    `Rack::Builder`, `Rack::Cascade`, `Rack::Head`, `Rack::Config`, `Rack::BodyProxy`, `Rack::MediaType`,
    `Rack::QueryParser`).
- **Explicit Harness Workarounds & Limitations**:
  - **Body iteration (`to_a` / `while` vs `body.each`)**: `format_response` uses `body.to_a` on
    `StreamingBody` (which delegates to `StreamingBody#each` internally) and an index `while` loop
    on `Array` because Indus currently lowers `body.each { ... }` on `:dyn` to `Array#each` even
    when narrowed by `body.is_a?(StreamingBody)` (blocker #13 below).
  - **`StringInput` is deliberately minimal**: It is NOT a Rack 3-complete `rack.input` stream
    (uses character indexing rather than byte slicing, and does not implement `read(length, outbuf)`,
    `gets`, `each`, or `close`).
  - **Concrete `BadRequestError` rescue**: `ErrorCaptureMiddleware` rescues concrete `BadRequestError`
    (which includes `Rack::BadRequest`) and is NOT proof of `rescue Rack::BadRequest` (module rescue,
    blocker #8 below).

## Pinned Target Contract
- **Ruby**: `4.0.9`
- **Rack**: `3.2.7` (`sha256=93e13e1c24f93556671d85d2d79fa228c3485815c50d7e2f265b5330c6528fb7`)
- **Entry point** (aligned with `fizzy-oracle`): `app.call(env) -> [status, headers, body]`
  covering the 5-request auth/CSRF/JSON write+read contract (`302`, `401`, `422`, `201`, `200`)
  plus streaming body close (`200`), `404`, `Rack::BadRequest` (`400` + `rack.errors`), and
  unhandled `RuntimeError` propagation.

## Files
- `test/fixtures/rack_request/example_app.rb` — ordinary Rack 3 example app and middlewares
  (`TenantPrefixMiddleware`, `ErrorCaptureMiddleware`, `ExampleApp`) requiring pinned `rack-3.2.7`.
- `test/fixtures/rack_request/run_acceptance.rb` — deterministic 9-scenario acceptance driver.
- `test/host/rack_request_acceptance_test.rb` — CRuby 4.0.9 oracle vs Indus generated-execution
  acceptance test (plain + `INDUS_HEAP_MB=2`) and explicit blocker-refusal checks.

## Minimal Real Ruby Blockers Observed on Pinned Rack 3.2.7

Every blocker below was reproduced directly against unchanged `rack-3.2.7` or ordinary Rack 3
request code under Indus on Ruby 4.0.9:

| # | Source / Pattern | Indus Outcome | Category |
|---|------------------|---------------|----------|
| 1 | `rack/cascade.rb:46`, `rack/head.rb:18` (`body.respond_to?(:close)` on `:dyn`) | `lib/indus/types.rb:564`: `respond_to?(:close) on a tagged value: not supported` | Refusal |
| 2 | `rack/config.rb:13` (`Rack::Config.new(app) { \|env\| ... }`) | `lib/indus/lower.rb:4390`: `block passed to Rack::Config.new` | Refusal |
| 3 | `rack/body_proxy.rb:55` (`ruby2_keywords(:method_missing) if respond_to?(:ruby2_keywords, true)`) | `lib/indus/lower.rb:3695`: `unknown method respond_to?` in class body | Refusal |
| 4 | `rack/urlmap.rb:38` (`Regexp.quote(location)`) | `lib/indus/lower.rb:3695`: `unknown method quote` | Refusal |
| 5 | `rack/headers.rb:8` (`class Headers < Hash`) | `lib/indus/lower.rb:713`: `superclass Hash must be defined first for Rack::Headers` | Refusal |
| 6 | `rack/query_parser.rb:4` -> `require "uri"` (`URI::RFC2396_Parser`) | `lib/indus/lower.rb:1435`: `unsupported in class body URI::RFC2396_Parser: Prism::IfNode` | Refusal |
| 7 | `rack.rb:18-62` (`autoload :Config, "rack/config"`, etc.) | Autoloaded constants not loaded on reference (loader lane) | Loader gap |
| 8 | `rescue Rack::BadRequest => error` (module in `rescue`) | `lib/indus/lower.rb:1244`: `rescue needs a class name` | Refusal |
| 9 | `headers[key]` on `:dyn` from `[status, headers, body]` | `lib/indus/types.rb:1051`: `[] on a value that may be a Hash/Array/String or a MatchData` | Refusal |
| 10 | `rack/media_type.rb:18,37` (`content_type.split(SPLIT_PATTERN, 2)` / `.params`) | `.type` raises `undefined method 'size' for an instance of Regexp`; `.params` hits `SIGTRAP` (exit 133) | Runtime bug |
| 11 | `(env["a"] \|\| "").empty?` on heterogeneous `Hash` (`[:hash, :str, :dyn]`) | Compiles, then hits `SIGTRAP` (exit 133) at runtime | Runtime bug |
| 12 | `def f(h); orig = h["p"].to_s; raise "boom"; ensure; h["p"] = orig; end` | Fixed in separate `def..ensure` candidate patch (`lib/indus/lower.rb`: `rescued_bodies` + `@try_stack` unwind on `return`/`retry`) | Fixed separately |
| 13 | `body.each { \|c\| ... }` on `:dyn` narrowed by `body.is_a?(StreamingBody)` | Lowers as `Array#each`, raising `undefined method 'size' for an instance of StreamingBody` | Wrong answer |
| 14 | `begin ... body.each { \|c\| chunks << c } ... rescue ... end` | `lib/indus/types.rb:1004`: `type moved after the by-type rewrite: assumed [:exact, [:cell, :dyn]], now :dyn` | Settlement bug |
