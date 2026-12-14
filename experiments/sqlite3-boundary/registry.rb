# Builds an explicit Indus::Native::Registry for the SQLite3 boundary.
require_relative "../../lib/indus"

module SQLite3Boundary
  DEFAULT_DYLIB = File.expand_path("../../build/sqlite3-boundary/libindus_sqlite3_arena.dylib", __dir__)
  ADAPTER_PATH = File.expand_path("sqlite3_native_adapter.rb", __dir__)

  def self.build_registry(dylib_path: DEFAULT_DYLIB)
    registry = Indus::Native::Registry.new
    arena_lib = Indus::Native::Library.new(dylib_path)
    libc = Indus::Native::Library.new("/usr/lib/libSystem.B.dylib")

    registry.bind(:sqlite3_malloc, library: libc, symbol: "malloc", arguments: [:size_t], result: :pointer)
    registry.bind(:sqlite3_free, library: libc, symbol: "free", arguments: [:pointer], result: :void)

    bindings = {
      sqlite3_header_version_number: ["indus_sqlite3_header_version_number", [], :size_t],
      sqlite3_libversion_number: ["indus_sqlite3_libversion_number", [], :size_t],
      sqlite3_libversion: ["indus_sqlite3_libversion", [], :pointer],
      sqlite3_threadsafe: ["indus_sqlite3_threadsafe", [], :int32],
      sqlite3_arena_new: ["indus_sqlite3_arena_new", [], :pointer],
      sqlite3_arena_free: ["indus_sqlite3_arena_free", [:pointer], :void],
      sqlite3_arena_open_dbs: ["indus_sqlite3_arena_open_dbs", [:pointer], :int32],
      sqlite3_arena_open_stmts: ["indus_sqlite3_arena_open_stmts", [:pointer], :int32],
      sqlite3_db_alloc: ["indus_sqlite3_db_alloc", [:pointer], :pointer],
      sqlite3_stmt_alloc: ["indus_sqlite3_stmt_alloc", [:pointer], :pointer],
      sqlite3_open_v2: ["indus_sqlite3_open_v2", [:pointer, :pointer, :int32, :pointer], :int32],
      sqlite3_db_close: ["indus_sqlite3_db_close", [:pointer], :int32],
      sqlite3_db_closed: ["indus_sqlite3_db_closed", [:pointer], :int32],
      sqlite3_db_changes: ["indus_sqlite3_db_changes", [:pointer], :int32],
      sqlite3_db_total_changes: ["indus_sqlite3_db_total_changes", [:pointer], :int32],
      sqlite3_db_last_insert_rowid: ["indus_sqlite3_db_last_insert_rowid", [:pointer], :size_t],
      sqlite3_db_errcode: ["indus_sqlite3_db_errcode", [:pointer], :int32],
      sqlite3_db_errmsg: ["indus_sqlite3_db_errmsg", [:pointer], :pointer],
      sqlite3_db_busy_timeout: ["indus_sqlite3_db_busy_timeout", [:pointer, :int32], :int32],
      sqlite3_db_extended_result_codes: ["indus_sqlite3_db_extended_result_codes", [:pointer, :int32], :int32],
      sqlite3_db_autocommit: ["indus_sqlite3_db_autocommit", [:pointer], :int32],
      sqlite3_db_disable_quirk_mode: ["indus_sqlite3_db_disable_quirk_mode", [:pointer], :int32],
      sqlite3_db_filename: ["indus_sqlite3_db_filename", [:pointer, :pointer], :pointer],
      sqlite3_stmt_prepare: ["indus_sqlite3_stmt_prepare", [:pointer, :pointer, :pointer, :size_t], :int32],
      sqlite3_stmt_remainder: ["indus_sqlite3_stmt_remainder", [:pointer], :pointer],
      sqlite3_stmt_close: ["indus_sqlite3_stmt_close", [:pointer], :int32],
      sqlite3_stmt_closed: ["indus_sqlite3_stmt_closed", [:pointer], :int32],
      sqlite3_stmt_done: ["indus_sqlite3_stmt_done", [:pointer], :int32],
      sqlite3_stmt_reset: ["indus_sqlite3_stmt_reset", [:pointer], :int32],
      sqlite3_stmt_clear_bindings: ["indus_sqlite3_stmt_clear_bindings", [:pointer], :int32],
      sqlite3_stmt_bind_parameter_count: ["indus_sqlite3_stmt_bind_parameter_count", [:pointer], :int32],
      sqlite3_stmt_bind_parameter_index: ["indus_sqlite3_stmt_bind_parameter_index", [:pointer, :pointer], :int32],
      sqlite3_stmt_bind_null: ["indus_sqlite3_stmt_bind_null", [:pointer, :int32], :int32],
      sqlite3_stmt_bind_int64: ["indus_sqlite3_stmt_bind_int64", [:pointer, :int32, :size_t], :int32],
      sqlite3_stmt_bind_text: ["indus_sqlite3_stmt_bind_text", [:pointer, :int32, :pointer, :size_t], :int32],
      sqlite3_stmt_bind_blob: ["indus_sqlite3_stmt_bind_blob", [:pointer, :int32, :pointer, :size_t], :int32],
      sqlite3_stmt_step: ["indus_sqlite3_stmt_step", [:pointer], :int32],
      sqlite3_stmt_column_count: ["indus_sqlite3_stmt_column_count", [:pointer], :int32],
      sqlite3_stmt_column_type: ["indus_sqlite3_stmt_column_type", [:pointer, :int32], :int32],
      sqlite3_stmt_column_int64: ["indus_sqlite3_stmt_column_int64", [:pointer, :int32], :size_t],
      sqlite3_stmt_column_bytes: ["indus_sqlite3_stmt_column_bytes", [:pointer, :int32], :int32],
      sqlite3_stmt_column_text: ["indus_sqlite3_stmt_column_text", [:pointer, :int32], :pointer],
      sqlite3_stmt_column_blob: ["indus_sqlite3_stmt_column_blob", [:pointer, :int32], :pointer],
      sqlite3_stmt_column_name: ["indus_sqlite3_stmt_column_name", [:pointer, :int32], :pointer],
      sqlite3_stmt_column_decltype: ["indus_sqlite3_stmt_column_decltype", [:pointer, :int32], :pointer],
      sqlite3_stmt_sql: ["indus_sqlite3_stmt_sql", [:pointer], :pointer],
    }

    bindings.each do |key, (symbol, arguments, result)|
      registry.bind(key, library: arena_lib, symbol: symbol, arguments: arguments, result: result)
    end

    registry.root(:sqlite3_arena, allocate: :sqlite3_arena_new, release: :sqlite3_arena_free)
    registry.words(:"SQLite3::Database", :sqlite3_db)
    registry.words(:"SQLite3::Statement", :sqlite3_stmt)
    registry.arena_class(:"SQLite3::Database", root: :sqlite3_arena, allocate: :sqlite3_db_alloc, word: :sqlite3_db)
    registry.arena_class(:"SQLite3::Statement", root: :sqlite3_arena, allocate: :sqlite3_stmt_alloc, word: :sqlite3_stmt)

    registry.feature("sqlite3/4.0/sqlite3_native.so", path: ADAPTER_PATH)
    registry.feature_alias("sqlite3/4.0/sqlite3_native", of: "sqlite3/4.0/sqlite3_native.so")
    registry.feature_alias("sqlite3/sqlite3_native", of: "sqlite3/4.0/sqlite3_native.so")

    registry
  end
end
