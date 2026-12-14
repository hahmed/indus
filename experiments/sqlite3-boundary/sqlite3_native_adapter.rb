# Explicit Indus native-feature adapter for sqlite3_native.
# Wraps real libsqlite3 via run-owned C arena (sqlite3_arena.c).
# Unchanged sqlite3-2.9.6-arm64-darwin Ruby wrappers sit on top of this boundary.

def __indus_sqlite3_copy_bytes(address, input)
  i = 0
  len = input.bytesize
  while i < len
    __st8(address, i, __byte_at(input, i))
    i += 1
  end
end

def __indus_sqlite3_c_string(address)
  return "" if address == 0
  length = 0
  while __ld8(address, length) != 0
    length += 1
  end
  output = __salloc(length)
  i = 0
  while i < length
    __st8(output, i, __ld8(address, i))
    i += 1
  end
  output
end

def __indus_sqlite3_bytes_from_ptr(address, length)
  return "" if address == 0 || length <= 0
  output = __salloc(length)
  i = 0
  while i < length
    __st8(output, i, __ld8(address, i))
    i += 1
  end
  output
end

def __indus_sqlite3_raise(code, message, sql = nil)
  primary = code & 0xff
  error = case primary
  when 1 then SQLite3::SQLException.new(message)
  when 2 then SQLite3::InternalException.new(message)
  when 3 then SQLite3::PermissionException.new(message)
  when 4 then SQLite3::AbortException.new(message)
  when 5 then SQLite3::BusyException.new(message)
  when 6 then SQLite3::LockedException.new(message)
  when 7 then SQLite3::MemoryException.new(message)
  when 8 then SQLite3::ReadOnlyException.new(message)
  when 9 then SQLite3::InterruptException.new(message)
  when 10 then SQLite3::IOException.new(message)
  when 11 then SQLite3::CorruptException.new(message)
  when 12 then SQLite3::NotFoundException.new(message)
  when 13 then SQLite3::FullException.new(message)
  when 14 then SQLite3::CantOpenException.new(message)
  when 15 then SQLite3::ProtocolException.new(message)
  when 16 then SQLite3::EmptyException.new(message)
  when 17 then SQLite3::SchemaChangedException.new(message)
  when 18 then SQLite3::TooBigException.new(message)
  when 19 then SQLite3::ConstraintException.new(message)
  when 20 then SQLite3::MismatchException.new(message)
  when 21 then SQLite3::MisuseException.new(message)
  when 22 then SQLite3::UnsupportedException.new(message)
  when 23 then SQLite3::AuthorizationException.new(message)
  when 24 then SQLite3::FormatException.new(message)
  when 25 then SQLite3::RangeException.new(message)
  when 26 then SQLite3::NotADatabaseException.new(message)
  else SQLite3::Exception.new(message)
  end
  error.__indus_sqlite3_set_error_fields(code, sql, -1)
  raise error
end

if __native_call(:sqlite3_header_version_number) != __native_call(:sqlite3_libversion_number)
  __native_fatal_refusal("SQLite3 header/provider version mismatch")
end

module SQLite3
  class Exception < ::StandardError
    def __indus_sqlite3_set_error_fields(code, sql, offset)
      @code = code
      @sql = sql
      @sql_offset = offset
      self
    end
  end

  SQLITE_VERSION_NUMBER = __native_call(:sqlite3_libversion_number)
  SQLITE_VERSION = __indus_sqlite3_c_string(__native_call(:sqlite3_libversion))
  SQLITE_LOADED_VERSION = SQLITE_VERSION
  SQLITE_PACKAGED_LIBRARIES = false
  SQLITE_PRECOMPILED_LIBRARIES = false

  def self.libversion
    __native_call(:sqlite3_libversion_number)
  end

  def self.threadsafe
    __native_call(:sqlite3_threadsafe)
  end

  def self.sqlcipher?
    false
  end

  def self.status(*)
    __native_unavailable("SQLite3.status is not yet bound")
  end

  module Constants
    module Open
      READONLY = 0x00000001
      READWRITE = 0x00000002
      CREATE = 0x00000004
      DELETEONCLOSE = 0x00000008
      EXCLUSIVE = 0x00000010
      AUTOPROXY = 0x00000020
      URI = 0x00000040
      MEMORY = 0x00000080
      MAIN_DB = 0x00000100
      TEMP_DB = 0x00000200
      TRANSIENT_DB = 0x00000400
      MAIN_JOURNAL = 0x00000800
      TEMP_JOURNAL = 0x00001000
      SUBJOURNAL = 0x00002000
      MASTER_JOURNAL = 0x00004000
      SUPER_JOURNAL = 0x00004000
      NOMUTEX = 0x00008000
      FULLMUTEX = 0x00010000
      SHAREDCACHE = 0x00020000
      PRIVATECACHE = 0x00040000
      WAL = 0x00080000
    end
  end

  # CRuby defines SQLite3::Blob < String. Indus does not yet support distinct
  # String subclasses without erasing identity, so Blob construction explicitly
  # refuses rather than faking Object-layout inheritance.
  class Blob
    def initialize(*)
      __native_unavailable("SQLite3::Blob < String requires shared String-subclass representation")
    end
  end

  class Database
    def __indus_sqlite3_db_handle
      __native_word_get(:sqlite3_db)
    end

    def close
      handle = __native_word_get(:sqlite3_db)
      rc = __native_call(:sqlite3_db_close, handle)
      __indus_sqlite3_raise(rc, errmsg) if rc != 0
      self
    end

    def closed?
      __native_call(:sqlite3_db_closed, __native_word_get(:sqlite3_db)) != 0
    end

    def changes
      __native_call(:sqlite3_db_changes, __native_word_get(:sqlite3_db))
    end

    def total_changes
      __native_call(:sqlite3_db_total_changes, __native_word_get(:sqlite3_db))
    end

    def last_insert_row_id
      __native_call(:sqlite3_db_last_insert_rowid, __native_word_get(:sqlite3_db))
    end

    def errcode
      __native_call(:sqlite3_db_errcode, __native_word_get(:sqlite3_db))
    end

    def errmsg
      __indus_sqlite3_c_string(__native_call(:sqlite3_db_errmsg, __native_word_get(:sqlite3_db)))
    end

    def busy_timeout=(ms)
      rc = __native_call(:sqlite3_db_busy_timeout, __native_word_get(:sqlite3_db), ms)
      __indus_sqlite3_raise(rc, errmsg) if rc != 0
      ms
    end

    def extended_result_codes=(onoff)
      flag = onoff ? 1 : 0
      rc = __native_call(:sqlite3_db_extended_result_codes, __native_word_get(:sqlite3_db), flag)
      __indus_sqlite3_raise(rc, errmsg) if rc != 0
      onoff
    end

    def transaction_active?
      __native_call(:sqlite3_db_autocommit, __native_word_get(:sqlite3_db)) == 0
    end

    def collation(*); __native_unavailable("SQLite3::Database#collation requires C callbacks"); end
    def trace(*); __native_unavailable("SQLite3::Database#trace requires C callbacks"); end
    def define_function(*); __native_unavailable("SQLite3::Database#define_function requires C callbacks"); end
    def define_function_with_flags(*); __native_unavailable("SQLite3::Database#define_function_with_flags requires C callbacks"); end
    def interrupt; __native_unavailable("SQLite3::Database#interrupt is not yet bound"); end
    def complete?(*); __native_unavailable("SQLite3::Database#complete? is not yet bound"); end
    def authorizer=(*); __native_unavailable("SQLite3::Database#authorizer= requires C callbacks"); end
    def busy_handler(*); __native_unavailable("SQLite3::Database#busy_handler requires C callbacks"); end
    def statement_timeout=(*); __native_unavailable("SQLite3::Database#statement_timeout= requires C callbacks"); end
    def enable_load_extension(*); __native_unavailable("SQLite3::Database#enable_load_extension is not yet bound"); end

    private

def __native_allocate_from_arena
  if __native_root_address(:sqlite3_arena) == 0
    __native_root_allocate(:sqlite3_arena)
  end
  address = __native_call(:sqlite3_db_alloc, __native_root_address(:sqlite3_arena))
  raise "native arena allocation failed" if address == 0
  __native_word_set(:sqlite3_db, address)
end

    def open_v2(file, flags, zvfs)
      handle = __native_word_get(:sqlite3_db)
      file_buf = __native_call(:sqlite3_malloc, file.bytesize + 1)
      raise "native SQLite3 filename allocation failed" if file_buf == 0
      zvfs_buf = 0
      begin
        __indus_sqlite3_copy_bytes(file_buf, file)
        __st8(file_buf, file.bytesize, 0)
        if zvfs
          zvfs_buf = __native_call(:sqlite3_malloc, zvfs.bytesize + 1)
          raise "native SQLite3 zvfs allocation failed" if zvfs_buf == 0
          __indus_sqlite3_copy_bytes(zvfs_buf, zvfs)
          __st8(zvfs_buf, zvfs.bytesize, 0)
        end
        rc = __native_call(:sqlite3_open_v2, handle, file_buf, flags, zvfs_buf)
        __indus_sqlite3_raise(rc, errmsg) if rc != 0
      ensure
        __native_call(:sqlite3_free, file_buf)
        __native_call(:sqlite3_free, zvfs_buf) if zvfs_buf != 0
      end
      self
    end

    def open16(*)
      __native_unavailable("SQLite3::Database#open16 is not yet bound")
    end

    def discard
      __native_unavailable("SQLite3::Database#discard is not yet bound")
    end

    def define_aggregator2(*)
      __native_unavailable("SQLite3::Database#define_aggregator2 requires C callbacks")
    end

    def disable_quirk_mode
      rc = __native_call(:sqlite3_db_disable_quirk_mode, __native_word_get(:sqlite3_db))
      __indus_sqlite3_raise(rc, errmsg) if rc != 0
      self
    end

    def exec_batch(*)
      __native_unavailable("SQLite3::Database#exec_batch is not yet bound")
    end

    def db_filename(db_name)
      buf = __native_call(:sqlite3_malloc, db_name.bytesize + 1)
      raise "native SQLite3 db_name allocation failed" if buf == 0
      begin
        __indus_sqlite3_copy_bytes(buf, db_name)
        __st8(buf, db_name.bytesize, 0)
        ptr = __native_call(:sqlite3_db_filename, __native_word_get(:sqlite3_db), buf)
        ptr == 0 ? nil : __indus_sqlite3_c_string(ptr)
      ensure
        __native_call(:sqlite3_free, buf)
      end
    end

    def load_extension_internal(*)
      __native_unavailable("SQLite3::Database#load_extension_internal is not yet bound")
    end

    public
  end

  class Statement
    def close
      raise SQLite3::Exception, "cannot use a closed statement" if closed?
      __native_call(:sqlite3_stmt_close, __native_word_get(:sqlite3_stmt))
      self
    end

    def closed?
      __native_call(:sqlite3_stmt_closed, __native_word_get(:sqlite3_stmt)) != 0
    end

    def done?
      __native_call(:sqlite3_stmt_done, __native_word_get(:sqlite3_stmt)) != 0
    end

    def reset!
      raise SQLite3::Exception, "cannot use a closed statement" if closed?
      rc = __native_call(:sqlite3_stmt_reset, __native_word_get(:sqlite3_stmt))
      __indus_sqlite3_raise(rc, @connection.errmsg) if rc != 0
      self
    end

    def clear_bindings!
      raise SQLite3::Exception, "cannot use a closed statement" if closed?
      rc = __native_call(:sqlite3_stmt_clear_bindings, __native_word_get(:sqlite3_stmt))
      __indus_sqlite3_raise(rc, @connection.errmsg) if rc != 0
      self
    end

    def bind_parameter_count
      raise SQLite3::Exception, "cannot use a closed statement" if closed?
      __native_call(:sqlite3_stmt_bind_parameter_count, __native_word_get(:sqlite3_stmt))
    end

    def column_count
      raise SQLite3::Exception, "cannot use a closed statement" if closed?
      __native_call(:sqlite3_stmt_column_count, __native_word_get(:sqlite3_stmt))
    end

    def column_name(index)
      raise SQLite3::Exception, "cannot use a closed statement" if closed?
      ptr = __native_call(:sqlite3_stmt_column_name, __native_word_get(:sqlite3_stmt), index)
      ptr == 0 ? nil : __indus_sqlite3_c_string(ptr)
    end

    def column_decltype(index)
      raise SQLite3::Exception, "cannot use a closed statement" if closed?
      ptr = __native_call(:sqlite3_stmt_column_decltype, __native_word_get(:sqlite3_stmt), index)
      ptr == 0 ? nil : __indus_sqlite3_c_string(ptr)
    end

    def sql
      raise SQLite3::Exception, "cannot use a closed statement" if closed?
      ptr = __native_call(:sqlite3_stmt_sql, __native_word_get(:sqlite3_stmt))
      ptr == 0 ? nil : __indus_sqlite3_c_string(ptr)
    end

    def bind_param(param, value)
      raise SQLite3::Exception, "cannot use a closed statement" if closed?
      handle = __native_word_get(:sqlite3_stmt)
      index = if param.is_a?(Integer)
        param
      else
        name = param.to_s
        name = ":" + name unless name.start_with?(":") || name.start_with?("@") || name.start_with?("$")
        name_buf = __native_call(:sqlite3_malloc, name.bytesize + 1)
        raise "native SQLite3 param name allocation failed" if name_buf == 0
        begin
          __indus_sqlite3_copy_bytes(name_buf, name)
          __st8(name_buf, name.bytesize, 0)
          __native_call(:sqlite3_stmt_bind_parameter_index, handle, name_buf)
        ensure
          __native_call(:sqlite3_free, name_buf)
        end
      end
      raise SQLite3::Exception, "no such bind parameter" if index == 0
      idx = index.to_i

      rc = if value.nil?
        __native_call(:sqlite3_stmt_bind_null, handle, idx)
      elsif value.is_a?(Integer)
        __native_call(:sqlite3_stmt_bind_int64, handle, idx, value)
      elsif value.is_a?(Float)
        __native_fatal_refusal("SQLite3 Float bind requires native double ABI")
      elsif value.is_a?(String)
        buf = __native_call(:sqlite3_malloc, value.bytesize + 1)
        raise "native SQLite3 text bind allocation failed" if buf == 0
        begin
          __indus_sqlite3_copy_bytes(buf, value)
          __native_call(:sqlite3_stmt_bind_text, handle, idx, buf, value.bytesize)
        ensure
          __native_call(:sqlite3_free, buf)
        end
      elsif value.class.to_s == "Integer"
        __native_fatal_refusal("SQLite3 Bignum/out-of-int64 bind requires double ABI")
      else
        raise RuntimeError, "can't prepare #{value.class}"
      end
      __indus_sqlite3_raise(rc, @connection.errmsg) if rc != 0
      self
    end

    def step
      raise SQLite3::Exception, "cannot use a closed statement" if closed?
      handle = __native_word_get(:sqlite3_stmt)
      rc = __native_call(:sqlite3_stmt_step, handle)
      return nil if rc == 101
      if rc == 100
        count = __native_call(:sqlite3_stmt_column_count, handle)
        row = []
        i = 0
        while i < count
          col_type = __native_call(:sqlite3_stmt_column_type, handle, i)
          val = if col_type == 1
            __native_call(:sqlite3_stmt_column_int64, handle, i)
          elsif col_type == 2
            __native_fatal_refusal("SQLite3 Float column requires native double ABI")
          elsif col_type == 3
            ptr = __native_call(:sqlite3_stmt_column_text, handle, i)
            len = __native_call(:sqlite3_stmt_column_bytes, handle, i)
            __indus_sqlite3_bytes_from_ptr(ptr, len)
          elsif col_type == 4
            ptr = __native_call(:sqlite3_stmt_column_blob, handle, i)
            len = __native_call(:sqlite3_stmt_column_bytes, handle, i)
            __indus_sqlite3_bytes_from_ptr(ptr, len)
          else
            nil
          end
          row << val
          i += 1
        end
        return row
      end
      __indus_sqlite3_raise(rc, @connection.errmsg)
    end

    def named_params; __native_unavailable("SQLite3::Statement#named_params is not yet bound"); end
    def expanded_sql; __native_unavailable("SQLite3::Statement#expanded_sql is not yet bound"); end
    def database_name(*); __native_unavailable("SQLite3::Statement#database_name is not yet bound"); end
    def memused; __native_unavailable("SQLite3::Statement#memused is not yet bound"); end

    private

def __native_allocate_from_arena
  if __native_root_address(:sqlite3_arena) == 0
    __native_root_allocate(:sqlite3_arena)
  end
  address = __native_call(:sqlite3_stmt_alloc, __native_root_address(:sqlite3_arena))
  raise "native arena allocation failed" if address == 0
  __native_word_set(:sqlite3_stmt, address)
end

    def prepare(db, sql)
      handle = __native_word_get(:sqlite3_stmt)
      buf = __native_call(:sqlite3_malloc, sql.bytesize + 1)
      raise "native SQLite3 sql allocation failed" if buf == 0
      begin
        __indus_sqlite3_copy_bytes(buf, sql)
        __st8(buf, sql.bytesize, 0)
        rc = __native_call(:sqlite3_stmt_prepare, handle, db.__indus_sqlite3_db_handle, buf, sql.bytesize)
        __indus_sqlite3_raise(rc, db.errmsg, sql) if rc != 0
      ensure
        __native_call(:sqlite3_free, buf)
      end
      __indus_sqlite3_c_string(__native_call(:sqlite3_stmt_remainder, handle))
    end

    def stats_as_hash; __native_unavailable("SQLite3::Statement#stats_as_hash is not yet bound"); end
    def stat_for(*); __native_unavailable("SQLite3::Statement#stat_for is not yet bound"); end

    public
  end
end
