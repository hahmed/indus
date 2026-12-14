#!/usr/bin/env ruby
# Runs the isolated SQLite3 native-boundary proof and unchanged-gem blocker probes.
#
# Honest scope label:
# - Native boundary: narrow C-library bridge (sqlite3_arena.c + sqlite3_native_adapter.rb)
#   to real libsqlite3 (Homebrew 3.54.1, header-checked), NOT execution of original
#   ext/sqlite3/*.c C-API method bodies and NOT the gem's embedded 3.53.2 amalgamation.
# - Ruby wrappers: unchanged sqlite3-2.9.6-arm64-darwin/lib/sqlite3/{constants,errors,
#   statement,resultset,value,pragmas,version}.rb loaded via INDUS_LOAD_PATH.
# - Blocked unchanged files: sqlite3/database.rb (blocked by sqlite3/fork_safety.rb ->
#   weakref -> Delegator < BasicObject) and sqlite3.rb (also blocked by dynamic
#   interpolated require inside begin/rescue).
require "tmpdir"
require "open3"
require "rbconfig"
require_relative "registry"

GEM_LIB = ENV.fetch("SQLITE3_GEM_LIB") do
  spec = Gem::Specification.find_by_name("sqlite3", "2.9.6")
  File.join(spec.full_gem_path, "lib")
end
RUBY409 = ENV.fetch("INDUS_RUBY409", RbConfig.ruby)

def cycle_body(db_path)
  <<~RUBY
    db = open_db(#{db_path.inspect})
    puts "closed_after_open=" + db.closed?.to_s
    puts "tx_before=" + db.transaction_active?.to_s

    s_ddl1 = SQLite3::Statement.new(db, 'CREATE TABLE "boards" ("id" blob PRIMARY KEY NOT NULL, "name" text NOT NULL, "updated_at" text NOT NULL)')
    s_ddl1.step
    s_ddl1.close

    s_ddl2 = SQLite3::Statement.new(db, 'CREATE TABLE "columns" ("id" blob PRIMARY KEY NOT NULL, "account_id" blob NOT NULL, "board_id" blob NOT NULL, "name" text NOT NULL, "color" text, "position" integer NOT NULL, "created_at" text NOT NULL, "updated_at" text NOT NULL)')
    s_ddl2.step
    s_ddl2.close

    board_id = "\\x01\\x9b\\x00\\x00\\x00\\x01\\x70\\x00\\x80\\x00\\x00\\x00\\x00\\x00\\x00\\x01".b
    acct_id  = "\\x01\\x9b\\x00\\x00\\x00\\x02\\x70\\x00\\x80\\x00\\x00\\x00\\x00\\x00\\x00\\x02".b
    col_id   = "\\x01\\x9b\\x00\\x00\\x00\\x03\\x70\\x00\\x80\\x00\\x00\\x00\\x00\\x00\\x00\\x03".b

    def bind_all(stmt, params)
      i = 0
      while i < params.size
        stmt.bind_param(i + 1, params[i])
        i += 1
      end
    end

    # Seed board (SQL BLOB storage proof via CAST(? AS BLOB); NOT native SQLite3::Blob bind / Fizzy UUID contract)
    s_board = SQLite3::Statement.new(db, 'INSERT INTO "boards" ("id", "name", "updated_at") VALUES (CAST(? AS BLOB), ?, ?)')
    bind_all(s_board, [board_id, "Roadmap", "2026-12-14T00:00:00Z"])
    s_board.step
    s_board.close
    puts "board_changes=" + db.changes.to_s + " total=" + db.total_changes.to_s

    # Transaction: BEGIN IMMEDIATE -> MAX(position) -> 8-bind INSERT RETURNING id -> UPDATE boards -> COMMIT
    s_begin = SQLite3::Statement.new(db, "BEGIN immediate TRANSACTION")
    s_begin.step
    s_begin.close
    puts "tx_in=" + db.transaction_active?.to_s

    s_max = SQLite3::Statement.new(db, 'SELECT MAX("columns"."position") FROM "columns" WHERE "columns"."board_id" = CAST(? AS BLOB)')
    s_max.bind_param(1, board_id)
    max_row = s_max.step
    s_max.close
    puts "max_pos_nil=" + max_row[0].nil?.to_s

    s_ins = SQLite3::Statement.new(db, 'INSERT INTO "columns" ("id", "account_id", "board_id", "name", "color", "position", "created_at", "updated_at") VALUES (CAST(? AS BLOB), CAST(? AS BLOB), CAST(? AS BLOB), ?, ?, ?, ?, ?) RETURNING "id"')
    bind_all(s_ins, [
      col_id,
      acct_id,
      board_id,
      "In Review",
      nil,
      1,
      "2026-12-14T00:01:00Z",
      "2026-12-14T00:01:00Z"
    ])
    ret_row = s_ins.step
    s_ins.close
    puts "returning_len=" + ret_row[0].bytesize.to_s + " returning_eq=" + (ret_row[0] == col_id).to_s + " hex=" + ret_row[0].unpack1("H*")

    s_upd = SQLite3::Statement.new(db, 'UPDATE "boards" SET "updated_at" = ? WHERE "boards"."id" = CAST(? AS BLOB)')
    bind_all(s_upd, ["2026-12-14T00:01:00Z", board_id])
    s_upd.step
    s_upd.close
    puts "upd_changes=" + db.changes.to_s

    s_commit = SQLite3::Statement.new(db, "COMMIT TRANSACTION")
    s_commit.step
    s_commit.close
    puts "tx_after=" + db.transaction_active?.to_s

    # Read via unchanged SQLite3::ResultSet and SQLite3::HashResultSet
    s_sel = SQLite3::Statement.new(db, 'SELECT "id", "name", "color", "position" FROM "columns" WHERE "board_id" = CAST(? AS BLOB) ORDER BY "position" ASC')
    s_sel.bind_param(1, board_id)
    puts "cols=" + s_sel.columns.join(",")
    puts "types=" + s_sel.types.join(",")
    rs = SQLite3::ResultSet.new(db, s_sel)
    rows = rs.to_a
    puts "row_count=" + rows.size.to_s
    puts "row0_id_eq=" + (rows[0][0] == col_id).to_s + " name=" + rows[0][1] + " color_nil=" + rows[0][2].nil?.to_s + " pos=" + rows[0][3].to_s
    s_sel.reset!
    hrs = SQLite3::HashResultSet.new(db, s_sel)
    hrow = hrs.next
    puts "hrow_name=" + hrow["name"] + " hrow_pos=" + hrow["position"].to_s
    s_sel.close

    # Error path & cleanup: duplicate PRIMARY KEY triggers SQLite3::ConstraintException inside a rolled-back tx
    s_b2 = SQLite3::Statement.new(db, "BEGIN immediate TRANSACTION")
    s_b2.step
    s_b2.close
    err_kind = "none"
    s_dup = SQLite3::Statement.new(db, 'INSERT INTO "boards" ("id", "name", "updated_at") VALUES (CAST(? AS BLOB), ?, ?)')
    begin
      bind_all(s_dup, [board_id, "Dup", "2026-12-14T00:02:00Z"])
      s_dup.step
    rescue SQLite3::ConstraintException => e
      err_kind = "ConstraintException"
    ensure
      s_dup.close unless s_dup.closed?
    end
    s_rb = SQLite3::Statement.new(db, "ROLLBACK TRANSACTION")
    s_rb.step
    s_rb.close
    puts "dup_err=" + err_kind + " tx_after_rb=" + db.transaction_active?.to_s

    db.close
    puts "closed_after_close=" + db.closed?.to_s

    # Reopen persisted scratch DB file and verify durable state
    db2 = open_db(#{db_path.inspect})
    s_chk = SQLite3::Statement.new(db2, 'SELECT "id", "name", "position" FROM "columns" WHERE "board_id" = CAST(? AS BLOB)')
    s_chk.bind_param(1, board_id)
    prow = s_chk.step
    s_chk.close
    puts "reopen_id_eq=" + (prow[0] == col_id).to_s + " reopen_name=" + prow[1] + " reopen_pos=" + prow[2].to_s

    s_bchk = SQLite3::Statement.new(db2, 'SELECT "updated_at" FROM "boards" WHERE "id" = CAST(? AS BLOB)')
    s_bchk.bind_param(1, board_id)
    brow = s_bchk.step
    s_bchk.close
    puts "reopen_board_updated=" + brow[0]

    db2.close
    puts "reopen_closed=" + db2.closed?.to_s
  RUBY
end

def run_cruby_oracle(db_path)
  script = <<~RUBY
    require "sqlite3"
    def open_db(path)
      SQLite3::Database.new(path)
    end
    #{cycle_body(db_path)}
  RUBY
  out, err, status = Open3.capture3(RUBY409, "-I#{GEM_LIB}", "-e", script)
  raise "CRuby oracle failed (exit #{status.exitstatus}): #{err}" unless status.success?
  out
end

def run_indus_cycle(db_path)
  ENV["INDUS_LOAD_PATH"] = GEM_LIB
  registry = SQLite3Boundary.build_registry
  source = <<~RUBY
    require "sqlite3/4.0/sqlite3_native"
    require "sqlite3/constants"
    require "sqlite3/errors"
    require "sqlite3/statement"
    require "sqlite3/resultset"
    require "sqlite3/value"
    require "sqlite3/pragmas"
    require "sqlite3/version"

    def open_db(path)
      db = SQLite3::Database.new
      flags = SQLite3::Constants::Open::READWRITE | SQLite3::Constants::Open::CREATE
      db.send(:open_v2, path, flags, nil)
      db
    end

    #{cycle_body(db_path)}

    root = __native_root_address(:sqlite3_arena)
    open_dbs = __native_call(:sqlite3_arena_open_dbs, root)
    open_stmts = __native_call(:sqlite3_arena_open_stmts, root)
    if open_dbs != 0 || open_stmts != 0
      raise "leaked native handles: dbs=\#{open_dbs} stmts=\#{open_stmts}"
    end
  RUBY

  unit = Indus.compile(source, native: registry)
  out_path = File.join(File.dirname(db_path), "indus.stdout")
  File.open(out_path, "w") do |out_file|
    saved = $stdout.dup
    $stdout.reopen(out_file)
    begin
      status = Indus::Metal.run(unit)
      raise "Indus::Metal.run exited with #{status}" unless status == 0
    ensure
      $stdout.flush
      $stdout.reopen(saved)
      saved.close
    end
  end
  File.read(out_path)
rescue Exception => e
  if defined?(out_path) && out_path && File.exist?(out_path)
    $stderr.puts "--- PARTIAL INDUS STDOUT ---\n#{File.read(out_path)}--- END ---"
  end
  raise e
end

def run_probe
  ENV["INDUS_LOAD_PATH"] = GEM_LIB
  puts "=== Unchanged sqlite3-2.9.6-arm64-darwin Wrapper Probes ==="
  %w[sqlite3/constants sqlite3/errors sqlite3/resultset sqlite3/statement sqlite3/value sqlite3/pragmas sqlite3/version sqlite3/fork_safety sqlite3/database sqlite3].each do |feat|
    registry = SQLite3Boundary.build_registry
    src = if feat == "sqlite3"
      "require \"sqlite3\"\nputs 1\n"
    else
      "require \"sqlite3/4.0/sqlite3_native\"\nrequire #{feat.inspect}\nputs 1\n"
    end
    begin
      Indus.compile(src, native: registry)
      puts "COMPILE_OK  #{feat}"
    rescue => e
      puts "BLOCKED     #{feat} => #{e.class}: #{e.message.lines.first&.chomp}"
    end
  end
end

mode = ARGV[0] || "cycle"
case mode
when "cycle"
  Dir.mktmpdir("indus-sqlite3-proof-") do |dir|
    cruby_db = File.join(dir, "cruby.sqlite3")
    indus_db = File.join(dir, "indus.sqlite3")
    cruby_out = run_cruby_oracle(cruby_db)
    indus_out = run_indus_cycle(indus_db)
    if cruby_out != indus_out
      $stderr.puts "MISMATCH!\n--- CRUBY ---\n#{cruby_out}\n--- INDUS ---\n#{indus_out}"
      exit 1
    end
    puts "MATCH: CRuby 4.0.9 (sqlite3-2.9.6) == Indus generated execution (#{ENV['INDUS_HEAP_MB'] ? "INDUS_HEAP_MB=#{ENV['INDUS_HEAP_MB']}" : "default heap"})"
    puts indus_out
  end
when "probe"
  run_probe
else
  $stderr.puts "usage: #{$0} [cycle|probe]"
  exit 2
end
