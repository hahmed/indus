require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "open3"
require "rbconfig"
require_relative "../../experiments/sqlite3-boundary/registry"

class SQLite3BoundaryTest < Minitest::Test
  def explicit_provider_config
    prefix = ENV["SQLITE3_PREFIX"]
    if prefix && !prefix.empty?
      return [File.join(prefix, "include"), File.join(prefix, "lib"), "-lsqlite3"]
    end
    include_dir = ENV["SQLITE3_INCLUDE_DIR"]
    lib_dir = ENV["SQLITE3_LIB_DIR"]
    lib_path = ENV["SQLITE3_LIB_PATH"]
    if include_dir && !include_dir.empty? && lib_dir && !lib_dir.empty? && lib_path && !lib_path.empty?
      return [include_dir, lib_dir, lib_path]
    end
    nil
  end

  def setup
    config = explicit_provider_config
    unless config
      skip "explicit SQLite3 provider required: set SQLITE3_PREFIX or SQLITE3_INCLUDE_DIR + SQLITE3_LIB_DIR + SQLITE3_LIB_PATH"
    end
    include_dir, lib_dir, lib_arg = config
    @dir = Dir.mktmpdir("indus-sqlite3-test-")
    @dylib = File.join(@dir, "libindus_sqlite3_arena.dylib")
    source = File.expand_path("../../experiments/sqlite3-boundary/sqlite3_arena.c", __dir__)
    cmd = [
      "clang", "-Wall", "-Wextra", "-Werror", "-O2", "-dynamiclib",
      "-I#{include_dir}", "-L#{lib_dir}", lib_arg, "-Wl,-rpath,#{lib_dir}",
      source, "-o", @dylib
    ]
    output, status = Open3.capture2e(*cmd)
    raise "clang failed: #{output}" unless status.success?
    @arena_lib = Indus::Native::Library.new(@dylib)
    @gem_lib = File.join(Gem::Specification.find_by_name("sqlite3", "2.9.6").full_gem_path, "lib")
    @saved_load_path = ENV["INDUS_LOAD_PATH"]
    ENV["INDUS_LOAD_PATH"] = @gem_lib
  end

  def teardown
    if defined?(@saved_load_path)
      if @saved_load_path.nil?
        ENV.delete("INDUS_LOAD_PATH")
      else
        ENV["INDUS_LOAD_PATH"] = @saved_load_path
      end
    end
    FileUtils.remove_entry(@dir) if @dir && File.exist?(@dir)
  end

  def counter(name)
    Fiddle::Function.new(@arena_lib.symbol(name), [], Fiddle::TYPE_INT).call
  end

  def reset_counters
    Fiddle::Function.new(@arena_lib.symbol("indus_sqlite3_reset_counters"), [], Fiddle::TYPE_VOID).call
  end

  def capture_indus_run(unit, label, expected_status: 0)
    out_path = File.join(@dir, "#{label}.stdout")
    err_path = File.join(@dir, "#{label}.stderr")
    status = nil
    File.open(out_path, "w") do |out_file|
      File.open(err_path, "w") do |err_file|
        saved_out = $stdout.dup
        saved_err = $stderr.dup
        $stdout.reopen(out_file)
        $stderr.reopen(err_file)
        begin
          status = Indus::Metal.run(unit)
        ensure
          $stdout.flush
          $stderr.flush
          $stdout.reopen(saved_out)
          $stderr.reopen(saved_err)
          saved_out.close
          saved_err.close
        end
      end
    end
    assert_equal expected_status, status, "Indus::Metal.run status mismatch for #{label} (stderr: #{File.read(err_path)})"
    [File.read(out_path), File.read(err_path)]
  end

  def test_versioned_feature_names_and_path_traversal_refusal
    reg = Indus::Native::Registry.new
    adapter = SQLite3Boundary::ADAPTER_PATH
    reg.feature("sqlite3/4.0/sqlite3_native.so", path: adapter)
    reg.feature_alias("sqlite3/4.0/sqlite3_native", of: "sqlite3/4.0/sqlite3_native.so")
    assert reg.find_feature("sqlite3/4.0/sqlite3_native.so")
    assert reg.find_feature("sqlite3/4.0/sqlite3_native")

    %w[../foo.so a/../b.so a/./b.so a/.hidden/b.so a/4./b.so /abs/foo.so].each do |bad|
      assert_raises(Indus::Native::Error, "expected refusal for #{bad}") do
        reg.feature(bad, path: adapter)
      end
    end

    %w[../foo a/../b a/./b a/.hidden/b a/4./b /abs/foo].each do |bad|
      assert_raises(Indus::Native::Error, "expected alias refusal for #{bad}") do
        reg.feature_alias(bad, of: "sqlite3/4.0/sqlite3_native.so")
      end
    end
  end

  def test_isolated_sqlite3_cycle_matches_cruby_oracle
    reset_counters
    cruby_db = File.join(@dir, "cruby.sqlite3")
    indus_db = File.join(@dir, "indus.sqlite3")

    body = lambda do |db_path|
      <<~RUBY
        def bind_all(stmt, params)
          i = 0
          while i < params.size
            stmt.bind_param(i + 1, params[i])
            i += 1
          end
        end

        db = open_db(#{db_path.inspect})
        puts "open_closed=" + db.closed?.to_s

        s1 = SQLite3::Statement.new(db, 'CREATE TABLE "columns" ("id" blob PRIMARY KEY NOT NULL, "name" text NOT NULL, "delta" integer NOT NULL, "note" text, "position" integer NOT NULL)')
        s1.step
        s1.close

        col_id = "\\x01\\x9b\\x00\\x00\\x00\\x03\\x70\\x00\\x80\\x00\\x00\\x00\\x00\\x00\\x00\\x03".b

        sb = SQLite3::Statement.new(db, "BEGIN immediate TRANSACTION")
        sb.step
        sb.close
        puts "tx_active=" + db.transaction_active?.to_s

        si = SQLite3::Statement.new(db, 'INSERT INTO "columns" ("id", "name", "delta", "note", "position") VALUES (CAST(? AS BLOB), ?, ?, ?, ?) RETURNING "id"')
        bind_all(si, [col_id, "In Review", -42, nil, 1])
        ret = si.step
        si.close
        puts "ret_hex=" + ret[0].unpack1("H*") + " eq=" + (ret[0] == col_id).to_s

        sc = SQLite3::Statement.new(db, "COMMIT TRANSACTION")
        sc.step
        sc.close
        puts "changes=" + db.changes.to_s + " total=" + db.total_changes.to_s

        sq = SQLite3::Statement.new(db, 'SELECT "id", "name", "delta", "note", "position" FROM "columns" WHERE "id" = CAST(? AS BLOB)')
        sq.bind_param(1, col_id)
        puts "cols=" + sq.columns.join(",")
        puts "types=" + sq.types.join(",")
        rs = SQLite3::ResultSet.new(db, sq)
        rows = rs.to_a
        puts "row=" + rows[0][1] + ":" + rows[0][2].to_s + ":" + rows[0][3].nil?.to_s + ":" + rows[0][4].to_s
        sq.reset!
        hrs = SQLite3::HashResultSet.new(db, sq)
        h = hrs.next
        puts "hash=" + h["name"] + ":" + h["position"].to_s
        sq.close

        err_name = "none"
        sd = SQLite3::Statement.new(db, 'INSERT INTO "columns" ("id", "name", "delta", "note", "position") VALUES (CAST(? AS BLOB), ?, ?, ?, ?)')
        begin
          bind_all(sd, [col_id, "Dup", 0, "x", 2])
          sd.step
        rescue SQLite3::ConstraintException
          err_name = "ConstraintException"
        ensure
          sd.close unless sd.closed?
        end
        puts "err=" + err_name

        db.close
        puts "closed=" + db.closed?.to_s

        db2 = open_db(#{db_path.inspect})
        sp = SQLite3::Statement.new(db2, 'SELECT "id", "name", "delta", "position" FROM "columns"')
        prow = sp.step
        sp.close
        puts "reopen=" + prow[0].unpack1("H*") + ":" + prow[1] + ":" + prow[2].to_s + ":" + prow[3].to_s
        db2.close
      RUBY
    end

    cruby_script = <<~RUBY
      require "sqlite3"
      def open_db(path) = SQLite3::Database.new(path)
      #{body.call(cruby_db)}
    RUBY
    cruby_out, cruby_err, status = Open3.capture3(RbConfig.ruby, "-I#{@gem_lib}", "-e", cruby_script)
    assert status.success?, "CRuby oracle failed: #{cruby_err}"

    indus_source = <<~RUBY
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
        db.send(:open_v2, path, SQLite3::Constants::Open::READWRITE | SQLite3::Constants::Open::CREATE, nil)
        db
      end

      #{body.call(indus_db)}
    RUBY

    reg = SQLite3Boundary.build_registry(dylib_path: @dylib)
    unit = Indus.compile(indus_source, native: reg)
    indus_out, _ = capture_indus_run(unit, "cycle")

    assert_equal cruby_out, indus_out
    assert_equal 1, counter("indus_sqlite3_arena_releases")
    assert_equal 0, counter("indus_sqlite3_auto_finalized")
    assert_equal 0, counter("indus_sqlite3_auto_closed")
  end

  def test_closed_handle_and_zombie_close_semantics_match_cruby_oracle
    reset_counters
    body = <<~RUBY
      # 1. Closing DB with open statement succeeds (sqlite3_close_v2 zombie close)
      db1 = open_db(":memory:")
      s1 = SQLite3::Statement.new(db1, "SELECT 1")
      db1.close
      puts "db1_closed=" + db1.closed?.to_s
      db1.close
      puts "db1_double_close=ok"
      s1.close

      # 2. Closed statement operations raise SQLite3::Exception: cannot use a closed statement
      db2 = open_db(":memory:")
      st = SQLite3::Statement.new(db2, "SELECT ?")
      st.close

      begin
        st.close
        puts "double_close=ok"
      rescue SQLite3::Exception => e
        puts "double_close=" + e.message
      end

      begin
        st.step
        puts "closed_step=ok"
      rescue SQLite3::Exception => e
        puts "closed_step=" + e.message
      end

      begin
        st.reset!
        puts "closed_reset=ok"
      rescue SQLite3::Exception => e
        puts "closed_reset=" + e.message
      end

      begin
        st.clear_bindings!
        puts "closed_clear=ok"
      rescue SQLite3::Exception => e
        puts "closed_clear=" + e.message
      end

      begin
        st.bind_param(1, 7)
        puts "closed_bind=ok"
      rescue SQLite3::Exception => e
        puts "closed_bind=" + e.message
      end

      db2.close
    RUBY

    cruby_script = "require 'sqlite3'\ndef open_db(p) = SQLite3::Database.new(p)\n#{body}"
    cruby_out, cruby_err, status = Open3.capture3(RbConfig.ruby, "-I#{@gem_lib}", "-e", cruby_script)
    assert status.success?, "CRuby oracle failed: #{cruby_err}"

    indus_source = <<~RUBY
      require "sqlite3/4.0/sqlite3_native"
      require "sqlite3/constants"
      require "sqlite3/errors"
      require "sqlite3/statement"
      require "sqlite3/resultset"

      def open_db(path)
        db = SQLite3::Database.new
        db.send(:open_v2, path, SQLite3::Constants::Open::READWRITE | SQLite3::Constants::Open::CREATE, nil)
        db
      end

      #{body}
    RUBY

    reg = SQLite3Boundary.build_registry(dylib_path: @dylib)
    unit = Indus.compile(indus_source, native: reg)
    indus_out, _ = capture_indus_run(unit, "closed_semantics")
    assert_equal cruby_out, indus_out
    assert_equal 1, counter("indus_sqlite3_arena_releases")
    assert_equal 0, counter("indus_sqlite3_auto_finalized")
    assert_equal 0, counter("indus_sqlite3_auto_closed")
  end

  def test_arena_teardown_cleans_up_unclosed_statements_and_databases
    reset_counters
    db_path = File.join(@dir, "unclosed.sqlite3")
    source = <<~RUBY
      require "sqlite3/4.0/sqlite3_native"
      require "sqlite3/constants"
      require "sqlite3/errors"
      require "sqlite3/statement"
      require "sqlite3/resultset"

      db = SQLite3::Database.new
      db.send(:open_v2, #{db_path.inspect}, SQLite3::Constants::Open::READWRITE | SQLite3::Constants::Open::CREATE, nil)
      stmt = SQLite3::Statement.new(db, "SELECT 1")
      row = stmt.step
      puts row[0]
      # Deliberately leave stmt and db unclosed to verify arena teardown order.
    RUBY

    reg = SQLite3Boundary.build_registry(dylib_path: @dylib)
    unit = Indus.compile(source, native: reg)
    out, _ = capture_indus_run(unit, "unclosed")
    assert_equal "1\n", out
    assert_equal 1, counter("indus_sqlite3_arena_releases")
    assert_equal 1, counter("indus_sqlite3_auto_finalized")
    assert_equal 1, counter("indus_sqlite3_auto_closed")
  end

  def test_blob_subclass_and_unadmitted_native_methods_refuse_at_compile_time
    reg1 = SQLite3Boundary.build_registry(dylib_path: @dylib)
    src1 = <<~RUBY
      require "sqlite3/4.0/sqlite3_native"
      require "sqlite3/errors"
      db = SQLite3::Database.new
      db.authorizer = nil
    RUBY
    err1 = assert_raises(Indus::RequireError) { Indus.compile(src1, native: reg1) }
    assert_includes err1.message, "authorizer="

    reg2 = SQLite3Boundary.build_registry(dylib_path: @dylib)
    src2 = <<~RUBY
      require "sqlite3/4.0/sqlite3_native"
      SQLite3::Blob.new("abc")
    RUBY
    err2 = assert_raises(Indus::RequireError) { Indus.compile(src2, native: reg2) }
    assert_includes err2.message, "SQLite3::Blob < String"
  end

  def run_fatal_subprocess(indus_source)
    runner = <<~RUBY
      require_relative #{File.expand_path("../../experiments/sqlite3-boundary/registry", __dir__).inspect}
      ENV["INDUS_LOAD_PATH"] = #{@gem_lib.inspect}
      reg = SQLite3Boundary.build_registry(dylib_path: #{@dylib.inspect})
      unit = Indus.compile(#{indus_source.inspect}, native: reg)
      Indus::Metal.run(unit)
    RUBY
    Open3.capture3(RbConfig.ruby, "-e", runner)
  end

  def test_float_and_bignum_trigger_uncatchable_fatal_refusal_with_arena_cleanup
    # Float column in step cannot be rescued as a Ruby exception (exits 1 with arena cleanup)
    src1 = <<~RUBY
      require "sqlite3/4.0/sqlite3_native"
      require "sqlite3/constants"
      require "sqlite3/errors"
      require "sqlite3/statement"
      require "sqlite3/resultset"

      db = SQLite3::Database.new
      db.send(:open_v2, ":memory:", SQLite3::Constants::Open::READWRITE | SQLite3::Constants::Open::CREATE, nil)
      stmt = SQLite3::Statement.new(db, "SELECT 3.5")
      begin
        stmt.step
        puts "UNEXPECTED_RETURN"
      rescue Exception => e
        puts "UNEXPECTED_RESCUE:" + e.class.to_s
      end
    RUBY
    out1, err1, st1 = run_fatal_subprocess(src1)
    assert_equal 1, st1.exitstatus
    assert_equal "", out1
    assert_includes err1, "SQLite3 Float column requires native double ABI"

    # Bignum (9223372036854775808 = 2**63) bind cannot be rescued (exits 1 with arena cleanup)
    src2 = <<~RUBY
      require "sqlite3/4.0/sqlite3_native"
      require "sqlite3/constants"
      require "sqlite3/errors"
      require "sqlite3/statement"
      require "sqlite3/resultset"

      db = SQLite3::Database.new
      db.send(:open_v2, ":memory:", SQLite3::Constants::Open::READWRITE | SQLite3::Constants::Open::CREATE, nil)
      stmt = SQLite3::Statement.new(db, "SELECT ?")
      begin
        stmt.bind_param(1, 9223372036854775808)
        puts "UNEXPECTED_RETURN"
      rescue Exception => e
        puts "UNEXPECTED_RESCUE:" + e.class.to_s
      end
    RUBY
    out2, err2, st2 = run_fatal_subprocess(src2)
    assert_equal 1, st2.exitstatus
    assert_equal "", out2
    assert_includes err2, "SQLite3 Bignum/out-of-int64 bind"
  end

  def test_header_provider_version_mismatch_triggers_uncatchable_fatal_refusal
    include_dir, lib_dir, lib_arg = explicit_provider_config
    mismatch_c = File.join(@dir, "sqlite3_arena_mismatch.c")
    orig_src = File.read(File.expand_path("../../experiments/sqlite3-boundary/sqlite3_arena.c", __dir__))
    patched_src = orig_src.sub(
      "return (size_t)SQLITE_VERSION_NUMBER;",
      "return (size_t)(SQLITE_VERSION_NUMBER - 1);"
    )
    refute_equal orig_src, patched_src, "expected header version function in sqlite3_arena.c"
    File.write(mismatch_c, patched_src)
    mismatch_dylib = File.join(@dir, "libindus_sqlite3_arena_mismatch.dylib")
    cmd = [
      "clang", "-Wall", "-Wextra", "-Werror", "-O2", "-dynamiclib",
      "-I#{include_dir}", "-L#{lib_dir}", lib_arg, "-Wl,-rpath,#{lib_dir}",
      mismatch_c, "-o", mismatch_dylib
    ]
    output, status = Open3.capture2e(*cmd)
    raise "clang mismatch build failed: #{output}" unless status.success?

    src = <<~RUBY
      require "sqlite3/4.0/sqlite3_native"
      puts "UNEXPECTED_LOAD_OK"
    RUBY
    runner = <<~RUBY
      require_relative #{File.expand_path("../../experiments/sqlite3-boundary/registry", __dir__).inspect}
      ENV["INDUS_LOAD_PATH"] = #{@gem_lib.inspect}
      reg = SQLite3Boundary.build_registry(dylib_path: #{mismatch_dylib.inspect})
      unit = Indus.compile(#{src.inspect}, native: reg)
      Indus::Metal.run(unit)
    RUBY
    out, err, st = Open3.capture3(RbConfig.ruby, "-e", runner)
    assert_equal 1, st.exitstatus
    assert_equal "", out
    assert_includes err, "SQLite3 header/provider version mismatch"
  end

  def test_unchanged_wrapper_blockers_refuse_honestly
    %w[sqlite3/fork_safety sqlite3/database sqlite3].each do |feat|
      reg = SQLite3Boundary.build_registry(dylib_path: @dylib)
      src = feat == "sqlite3" ? "require \"sqlite3\"\nputs 1\n" : "require \"sqlite3/4.0/sqlite3_native\"\nrequire #{feat.inspect}\nputs 1\n"
      error = assert_raises(RuntimeError, "expected #{feat} to refuse at Delegator < BasicObject") do
        Indus.compile(src, native: reg)
      end
      assert_includes error.message, "BasicObject"
    end
  end
end
