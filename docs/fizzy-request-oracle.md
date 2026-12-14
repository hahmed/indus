# Fizzy Request Oracle and Dependency Map

This document defines the reference CRuby request oracle, isolated SQLite3
database contract, Rack 3 entry point, and end-to-end capability blocker map
for the first unchanged Fizzy/Rails database-backed request.

CRuby execution of this oracle establishes reference truth (HTTP status,
headers, JSON body, and persisted SQLite3 database effects). It is not native
Indus execution proof.

## Frozen Target Pins

Inspected read-only from the unchanged Fizzy checkout (`../../basecamp/fizzy`):

| Component | Pin | Source |
|---|---|---|
| Fizzy checkout | `804bd7f37d3cc2f78e7cb8779994560b317fa0c8` (`http3-quicsilver`) | `git rev-parse HEAD` |
| Ruby | `4.0.9` | `.ruby-version` |
| Rails | `8.2.0.alpha` (`rails/rails` @ `4658033fa3b391ab8a928994e12a30257a0afa22`) | `Gemfile.lock` |
| Rack | `3.2.7` | `Gemfile.lock` |
| SQLite3 gem / lib | `sqlite3` `2.9.6-arm64-darwin` / SQLite `3.53.2` | `Gemfile.lock` / CRuby |
| Date | `3.6.0` | `Gemfile.lock` |
| JSON | `2.21.2` | `Gemfile.lock` |
| Zeitwerk | `2.8.3` | `Gemfile.lock` |
| OpenSSL | `4.0.0` | `Gemfile.lock` |
| Concurrent Ruby | `1.3.8` | `Gemfile.lock` |

Prior Rails `8.1.4` / Date `3.5.1` evidence is a separate baseline and does not
substitute for these target pins.

## Selected DB-Backed Request

Primary write request:

- **Entry point**: `Rails.application.call(env) -> [status, headers, body]`
  (standard Rack 3 in-process request execution; distinct from TCP/HTTP3
  network-serving proof).
- **Route**: `POST /:external_account_id/boards/:board_id/columns.json`
  (`Boards::ColumnsController#create`, `app/controllers/boards/columns_controller.rb:20-27`)
- **Follow-up read**: `GET /:external_account_id/boards/:board_id/columns.json`
  (`Boards::ColumnsController#index`, `app/controllers/boards/columns_controller.rb:9-12`)

Why this endpoint is the smallest real end-to-end DB-backed request:

1. Exercises the full unchanged Fizzy middleware and controller stack:
   - Multi-tenant URL slug extraction (`AccountSlug::Extractor`,
     `config/initializers/tenanting/account_slug.rb:12-38`) performing an
     ActiveRecord lookup on `accounts.external_account_id`.
   - Legitimate Bearer access-token authentication
     (`Authentication#authenticate_by_bearer_token`,
     `app/controllers/concerns/authentication.rb:46-57`) enforcing
     `Identity::AccessToken#allows?(method)` (`read` vs `write`).
   - Legitimate account authorization (`Authorization#ensure_can_access_account`,
     `app/controllers/concerns/authorization.rb:31-38`) checking
     `Current.account.active? && Current.user&.active?`.
   - Legitimate CSRF configuration (`allow_forgery_protection = true`; JSON API
     requests without `Sec-Fetch-Site` are permitted by
     `RequestForgeryProtection#allowed_api_request?`,
     `app/controllers/concerns/request_forgery_protection.rb:13-15`).
   - Board access join check (`BoardScoped#set_board`,
     `app/controllers/concerns/board_scoped.rb:9-11`).
   - Real SQLite3 transactional write (`Column` creation with UUIDv7 16-byte
     BLOB primary key, `Column::Colored` default, `Column::Positioned`
     `MAX(position) + 1`, `belongs_to :board, touch: true`, and
     `after_save_commit` `cards.touch_all`).
   - Real Jbuilder JSON rendering
     (`app/views/boards/columns/show.json.jbuilder` ->
     `app/views/columns/_column.json.jbuilder`).
2. Avoids unrelated async/media fanout (no ActionMailer, ActiveJob enqueue,
   ActionCable broadcast, ActiveStorage/Vips, or WebPush calls).

## Isolated Scratch Database Contract

`tools/fizzy-request-oracle` isolates the child process from ambient database
and configuration selectors before booting Fizzy:

- Explicitly clears ambient `DATABASE_URL` and `*_DATABASE_URL` variables plus
  `STREAM_TRACE`, `DISABLE_CSP`, `CI`, `RAILS_MASTER_KEY`, and
  `SOLID_QUEUE_IN_PUMA`.
- Explicitly pins `RAILS_ENV=test`, `SAAS=false`, `DATABASE_ADAPTER=sqlite`,
  and `MULTI_TENANT=true`.
- Redirects `Rails.application.config.paths["config/database"]` to a temporary
  `database.yml` inside `Dir.mktmpdir` (`primary.sqlite3` and `cable.sqlite3`),
  and redirects `config.paths["log"]` and `BOOTSNAP_CACHE_DIR` into the same
  temporary directory.
- Enforces scratch-path isolation twice before any schema load, seed, or write:
  1. In `Rails.application.config.before_initialize` (verifying `database_configuration`
     entries are `sqlite3` and strictly under the scratch root, with no ambient
     `DATABASE_URL` selectors).
  2. Immediately after `Rails.application.initialize!` on all resolved
     `ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, include_hidden: true)`.
- Source audit of `config/initializers/*.rb`: `multi_db.rb:4` and
  `database_role_logging.rb:15` only inspect `ActiveRecord::Base.replica_configured?`
  (configuration metadata); `uuid_primary_keys.rb` and `uuid_framework_models.rb`
  register hooks without writing to disk.
- Loads `db/schema_sqlite.rb` into the scratch SQLite3 database and seeds
  minimal legitimate records via Fizzy's own models (`Identity`,
  `Identity::AccessToken` write + read, `Account.create_with_owner`, `Board`
  with `updated_at` seeded to `2020-01-01T00:00:00Z`).
- Performs a posthoc size+mtime sanity check on `storage/`, `log/`, and `tmp/`
  (`storage_log_tmp_mtime_changes == 0`). This is a posthoc sanity check on
  those directories, not a cryptographic full-tree content hash.

## Oracle Assertions (5-Request Structural & Relational Contract)

Raw JSON output includes dynamic UUIDv7 IDs, ISO8601 timestamps, and the
temporary `db_path`, so cross-engine comparison is **structural and relational**
(not raw byte-equality). The oracle emits a `canonical` block replacing dynamic
IDs with symbolic aliases (`<account_id>`, `<board_id>`, `<column_1_id>`) and
timestamps with `<iso8601_utc>` while asserting cross-field reference equality.
Timestamp verification checks strict ISO8601 UTC format and parsed UTC equality
within `< 1ms` of persisted `created_at` (relational schema check, not exact
sub-millisecond formatter equivalence).

1. **Unauthenticated `POST`**: `302` redirect to `http://example.org/session/new`;
   `columns` count remains `0`.
2. **Read-only Bearer token `POST`**: `401`; `columns` count remains `0`.
3. **Cross-site CSRF `POST`** (valid write Bearer token + `Sec-Fetch-Site: cross-site`):
   `422` (`ActionController::InvalidAuthenticityToken` rescued by
   `ActionDispatch::ShowExceptions`); `columns` count remains `0`. Proves
   `allow_forgery_protection` is genuinely active on `Boards::ColumnsController`.
4. **Write Bearer token `POST`** with `{"column":{"name":"In Review"}}`:
   - `201 Created`, `Content-Type: application/json; charset=utf-8`
   - `Location: /:external_account_id/boards/:board_id/columns/:id.json`
   - JSON body with `id`, `name: "In Review"`, `color: {"name":"Blue","value":"var(--color-card-default)"}`,
     ISO8601 UTC `created_at`, and `cards_url`
   - SQLite3 effects: `columns` count `0 -> 1`, persisted row with UUIDv7 `id`,
     matching `account_id` and `board_id`, `position == 1`, strict timestamp
     advance on `boards.updated_at` (`> 2020-01-01T00:00:00Z`), and captured
     `UPDATE "boards" SET "updated_at" = ?` SQL.
5. **Read-only Bearer token `GET`**: `200 OK`, JSON array of length `1`
   matching the `POST` response JSON.

## Observed SQLite3 SQL Profile

For the `POST` request (14 non-SCHEMA statements):

1. `SELECT "accounts".* FROM "accounts" WHERE "accounts"."external_account_id" = ? LIMIT ?`
2. `SELECT "identity_access_tokens".* FROM "identity_access_tokens" WHERE "identity_access_tokens"."token" = ? LIMIT ?`
3. `SELECT "identities".* FROM "identities" WHERE "identities"."id" = ? LIMIT ?`
4. `SELECT "users".* FROM "users" WHERE "users"."identity_id" = ? AND "users"."account_id" = ? LIMIT ?`
5. `SELECT "account_cancellations".* FROM "account_cancellations" WHERE "account_cancellations"."account_id" = ? LIMIT ?`
6. `SELECT 1 AS one FROM "account_imports" WHERE "account_imports"."account_id" = ? AND "account_imports"."status" IN (?, ?, ?) LIMIT ?`
7. `SELECT "boards".* FROM "boards" INNER JOIN "accesses" ON "boards"."id" = "accesses"."board_id" WHERE "accesses"."user_id" = ? AND "boards"."id" = ? LIMIT ?`
8. `BEGIN immediate TRANSACTION`
9. `SELECT "accounts".* FROM "accounts" WHERE "accounts"."id" = ? LIMIT ?`
10. `SELECT MAX("columns"."position") FROM "columns" WHERE "columns"."board_id" = ?`
11. `INSERT INTO "columns" ("id", "account_id", "board_id", "color", "created_at", "name", "position", "updated_at") VALUES (?, ?, ?, ?, ?, ?, ?, ?) RETURNING "id"`
12. `UPDATE "boards" SET "updated_at" = ? WHERE "boards"."id" = ?`
13. `COMMIT TRANSACTION`
14. `UPDATE "cards" SET "updated_at" = ? WHERE "cards"."column_id" = ?`

For the follow-up `GET` request (9 non-SCHEMA statements): the same 7
auth/tenant/board queries, plus ETag freshness
(`SELECT COUNT(*) AS "size", MAX("columns"."updated_at") AS timestamp FROM "columns" WHERE "columns"."board_id" = ?`)
and `SELECT "columns".* FROM "columns" WHERE "columns"."board_id" = ? ORDER BY "columns"."position" ASC`.

Key SQLite3 adapter requirements exercised: prepared statements with positional
`?` binds, 16-byte binary BLOB bind parameters and result values (UUIDv7 via
`config/initializers/uuid_primary_keys.rb`), `BEGIN immediate TRANSACTION` /
`COMMIT TRANSACTION`, `INSERT ... RETURNING "id"`, and aggregate queries.

## Dependency Inventory and Capability Blocker Map

Under `RAILS_ENV=test`, the 5-request oracle run loads **3,632** `$LOADED_FEATURES`
entries (167 Fizzy app files), **24** Rack middleware layers, **49** native
extensions (`.bundle`/`.so`, 48 without the `422` error-rendering path), and
**92** lazily autoloaded files during the first request (when `eager_load = false`).

### Measured Actual Target Frontier vs Predicted Downstream Blockers

- **Measured actual target frontier** (`tools/rails-boot ../../basecamp/fizzy rails indus`
  and `application indus` under Ruby `4.0.9`): both exit `1` during static
  require expansion at:
  `rails.rb -> application.rb -> key_generator.rb -> openssl.rb -> require 'openssl.so': no Ruby source found; native extensions are not supported (searched 302 load-path entries)`.
- **Predicted downstream blockers (not yet reached on the actual Fizzy target;
  note that `etc` is measured so far only on the older composed Rails `8.1.4`
  baseline)**:

1. **Request-path native extensions**:
   - `openssl.bundle` (`openssl` `4.0.0`): first boot blocker (`rails/application.rb -> key_generator.rb`).
   - `etc.bundle` (Ruby `4.0.9` stdlib): required by `concurrent-ruby` `1.3.8` (`processor_counter.rb`).
   - `date_core.bundle` (`date` `3.6.0`): ActiveSupport/ActiveRecord date/time parsing & formatting.
   - `sqlite3_native.bundle` (`sqlite3` `2.9.6-arm64-darwin`): all 14 `POST` + 9 `GET` SQL statements, BLOB UUIDs, `RETURNING "id"`, transactions.
   - `json/ext/parser.bundle` & `json/ext/generator.bundle` (`json` `2.21.2`): request JSON parsing and Jbuilder JSON emission.
   - `digest`, `digest/sha1`, `digest/sha2`, `strscan`, `stringio`, `cgi/escape`, `erb/escape`, `psych`, `bigdecimal`, `zlib`, `monitor`, `enc/*`.
2. **Boot-only native extensions pulled in by unchanged `config/application.rb`**:
   - `config/boot.rb` calls `require "bootsnap/setup"` (`bootsnap.bundle`, `msgpack.bundle`).
   - `config/application.rb` calls `Bundler.require(*Rails.groups)`, eagerly loading `bcrypt_ext`, `ffi_c`, `mittens/ext`, `nokogiri`, `prism`, `puma_http11`, `quicsilver`, `racc/cparse`, `stackprof`, `trilogy/cext`, `io/console`, `objspace`, and (in `:test`) `debug`.
3. **Loader / Zeitwerk / `ActiveSupport::Autoload`**:
   - Closed-world progression must handle `autoload`, `ActiveSupport::Autoload`, and Zeitwerk eager/lazy loading (92 files loaded lazily during the first request when `eager_load = false`).
4. **Rails Ruby semantics**:
   - `ActiveSupport::Concern`, `class_attribute`, `ActiveSupport::Callbacks`, `ActiveSupport::CurrentAttributes`, `ActionDispatch::Routing`, `ActiveRecord::Base` schema/attribute/UUID default hooks (`config/initializers/uuid_primary_keys.rb`), and `Jbuilder`.
5. **Rack 3 request boundary**:
   - `Rails.application.call(env)` across 24 middleware layers with Rack 3 `env`, `rack.input` (`StringIO`), streaming/iterable response body + `close`, and exception handling.

## Verification

```
ruby tools/fizzy-request-oracle ../../basecamp/fizzy
ruby test/host/fizzy_request_oracle_test.rb
```
