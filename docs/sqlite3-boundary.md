# SQLite3 database-native boundary (intermediate SQL computation proof)

This boundary exercises real `libsqlite3` SQL computation through Indus's
explicit in-process native registry (`Indus::Native::Registry`) and the
unchanged Ruby wrappers from Fizzy's pinned `sqlite3-2.9.6-arm64-darwin` gem
where currently loadable.

## Honest Scope & Distinction

1. **Provider & version pin**:
   - Fizzy's lockfile pins `sqlite3-2.9.6-arm64-darwin`, whose precompiled
     `sqlite3_native.bundle` statically embeds SQLite `3.53.2`.
   - This local arm64 Darwin proof links `experiments/sqlite3-boundary/sqlite3_arena.c`
     against Homebrew `libsqlite3` (`3.54.1`) and verifies
     `SQLITE_VERSION_NUMBER == sqlite3_libversion_number()` at runtime.
   - This is **not** a silent substitution for `3.53.2`; matching the exact
     `3.53.2` provider remains a separate build/provider pin step.
2. **Narrow C-library bridge vs original `ext/sqlite3/*.c` glue**:
   - `experiments/sqlite3-boundary/sqlite3_arena.c` and
     `experiments/sqlite3-boundary/sqlite3_native_adapter.rb` form a narrow,
     run-owned fixed-word C-ABI bridge directly over `libsqlite3` (no Ruby
     `VALUE`, no C callbacks, no conservative scanning).
   - This is **distinct** from executing original `ext/sqlite3/{sqlite3,database,statement,exception}.c`
     C-API method bodies. Unadmitted C methods (`authorizer=`, `busy_handler`,
     `create_function`, `collation`, `load_extension_internal`, `open16`,
     `named_params`, `stats_as_hash`, etc.) explicitly refuse via
     `__native_unavailable`.
3. **Unchanged Ruby wrappers executed**:
   - `sqlite3/constants.rb`, `sqlite3/errors.rb`, `sqlite3/statement.rb`,
     `sqlite3/resultset.rb`, `sqlite3/value.rb`, `sqlite3/pragmas.rb`,
     `sqlite3/version.rb` from `sqlite3-2.9.6-arm64-darwin` load and execute
     unchanged through `INDUS_LOAD_PATH`.
   - Supported cycle verified byte-for-byte against CRuby 4.0.9 (`sqlite3`
     `2.9.6`) on both default heap and `INDUS_HEAP_MB=2`:
     isolated scratch file open, DDL, `BEGIN immediate TRANSACTION` /
     `COMMIT` / `ROLLBACK`, 8-bind `INSERT ... RETURNING "id"` with 16-byte
     UUIDv7 binary BLOB **SQL BLOB storage proof** (via `CAST(? AS BLOB)` —
     explicitly **not** native `SQLite3::Blob` parameter binding or the
     original Fizzy UUID contract; `SQLite3::Blob.new` explicitly refuses at
     compile time via `__native_unavailable` until Indus has a distinct
     `String`-subclass representation rather than faking `Object` layout, so
     Fizzy's native `SQLite3::Blob` UUID bind path remains BLOCKED), text,
     signed int64, and `NULL` (`Float` bind/column and
     out-of-int64 `Big` bind trigger canonical non-catchable fatal refusal via
     `__native_fatal_refusal` with reverse-order arena cleanup), `UPDATE`,
     `SELECT` via unchanged `SQLite3::ResultSet` and `SQLite3::HashResultSet`,
     `columns`/`types`/`changes`/`total_changes`, `SQLite3::ConstraintException`
     rescue and statement cleanup, `sqlite3_close_v2` zombie-close and closed
     statement `SQLite3::Exception` semantics, close, reopen persistence check,
     close, and deterministic arena teardown (finalizing any unclosed statements
     before closing databases).

## Exact Remaining Blockers for Unchanged `require "sqlite3"` & ActiveRecord

1. **`sqlite3/fork_safety.rb` (required by `sqlite3/database.rb:8`)**:
   - `require "weakref"` -> `require "delegate"` -> `class Delegator < BasicObject`
     fails with `superclass BasicObject must be defined first for Delegator`.
   - Also requires `ObjectSpace::WeakMap` and `::Process.singleton_class.prepend`.
2. **`sqlite3.rb:2-7` dynamic native require**:
   - `begin; RUBY_VERSION =~ /(\d+\.\d+)/; require "sqlite3/#{$1}/sqlite3_native"; rescue LoadError; require "sqlite3/sqlite3_native"; end`
   - Indus's static `require` expander only expands top-level literal string
     requires.
3. **`sqlite3/statement.rb:54-64` (`Statement#bind_params`)**:
   - `Hash === var; var.each { |key, val| bind_param key, val }` does not narrow
     `var` to `Hash`, causing `ambiguous yielding method each: receiver class is
     not known` when both `Statement` and `ResultSet` define `each`.
   - Homogeneous vs heterogeneous bind arrays across callers also hit Indus's
     single-container-shape check on `*bind_vars`.
4. **Sustained-lifetime reclamation**:
   - Explicit `#close` immediately calls `sqlite3_finalize` / `sqlite3_close`,
     while arena record structs are reclaimed at run end. Sustained
     request-loop reclamation will consume Lane 04's shared ownership contract.
