# Owned compiler adapter for real Date native instance computation.
# Executes unchanged original date_core.c pure-C calendar helpers with inline
# scalar native words (zero C heap allocation, zero arena, zero GC scanning).
require "json"
require "digest"

module DateRuntime
  EXPECTED_ROLE = "ORIGINAL_PURE_C_DATE_CALENDAR_COMPUTATION_WITH_INLINE_SCALAR_PAYLOAD_NOT_ORIGINAL_RUBY_C_METHOD_BODIES"

  SIGNATURES = {
    dr_open: [[], :pointer],
    dr_close: [[:pointer], :void],
    dr_alloc_w0: [[], :size_t],
    dr_alloc_w2: [[], :size_t],
    dr_civil_status: [[:size_t, :size_t, :size_t, :int32, :size_t], :int32],
    dr_civil_w0: [[:size_t, :size_t, :size_t, :int32, :size_t], :size_t],
    dr_civil_w1: [[:size_t, :size_t, :size_t, :int32, :size_t], :size_t],
    dr_civil_w2: [[:size_t, :size_t, :size_t, :int32, :size_t], :size_t],
    dr_year: [[:size_t, :size_t, :size_t], :size_t],
    dr_mon: [[:size_t, :size_t, :size_t], :size_t],
    dr_mday: [[:size_t, :size_t, :size_t], :size_t],
  }.freeze

  ALLOCATOR_STAGE = <<~'RUBY'
    def __native_allocate_date
      if __native_root_address(:date_runtime_guard) == 0
        __native_root_allocate(:date_runtime_guard)
      end
      __native_word_set(:date_w0, __native_call(:dr_alloc_w0))
      __native_word_set(:date_w1, 0)
      __native_word_set(:date_w2, __native_call(:dr_alloc_w2))
    end
  RUBY

  INIT_HELPER_STAGE = <<~'RUBY'
    def __native_init_date_civil(year, month, mday, start)
      y_int = 0
      if year.is_a?(Integer)
        if year < -2147483648 || year > 2147483647
          __native_fatal_refusal("unsupported Date.new out-of-domain year (outside int32)")
        end
        y_int = year.to_i
      elsif year.is_a?(Numeric)
        __native_fatal_refusal("unsupported Date.new out-of-domain year (non-fixnum Numeric)")
      else
        raise TypeError, "invalid year (not numeric)"
      end

      m_int = 0
      if month.is_a?(Integer)
        if month < -2147483648 || month > 2147483647
          __native_fatal_refusal("unsupported Date.new out-of-domain month (outside int32)")
        end
        m_int = month.to_i
      elsif month.is_a?(Numeric)
        __native_fatal_refusal("unsupported Date.new out-of-domain month (non-fixnum Numeric)")
      else
        raise TypeError, "invalid month (not numeric)"
      end

      d_int = 0
      if mday.is_a?(Integer)
        if mday < -2147483648 || mday > 2147483647
          __native_fatal_refusal("unsupported Date.new out-of-domain day (outside int32)")
        end
        d_int = mday.to_i
      elsif mday.is_a?(Numeric)
        __native_fatal_refusal("unsupported Date.new out-of-domain day (non-fixnum Numeric)")
      else
        raise TypeError, "invalid day (not numeric)"
      end

      sg_mode = 0
      sg_int = 0
      if start.is_a?(Integer)
        if start < -2147483648 || start > 2147483647
          __native_fatal_refusal("unsupported Date.new invalid start warning")
        end
        sg_mode = 0
        sg_int = start.to_i
      elsif start.is_a?(Float)
        if start == Float::INFINITY
          sg_mode = 1
          sg_int = 0
        elsif start == -Float::INFINITY
          sg_mode = 2
          sg_int = 0
        elsif start.nan? || start < -2147483648.0 || start > 2147483647.0
          __native_fatal_refusal("unsupported Date.new invalid start warning")
        elsif start == start.to_i
          sg_mode = 0
          sg_int = start.to_i
        else
          __native_fatal_refusal("unsupported Date.new fractional start calendar")
        end
      elsif start.is_a?(Numeric)
        __native_fatal_refusal("unsupported Date.new non-Integer/Float start calendar coercion")
      else
        raise TypeError, "no implicit conversion to float from #{start.class}"
      end

      y_val = (y_int + 1) - 1
      m_val = (m_int + 1) - 1
      d_val = (d_int + 1) - 1
      mode_val = (sg_mode + 1) - 1
      s_val = (sg_int + 1) - 1
      status = __native_call(:dr_civil_status, y_val, m_val, d_val, mode_val, s_val)
      if status == 0
        __native_word_set(:date_w0, __native_call(:dr_civil_w0, y_val, m_val, d_val, mode_val, s_val))
        __native_word_set(:date_w1, __native_call(:dr_civil_w1, y_val, m_val, d_val, mode_val, s_val))
        __native_word_set(:date_w2, __native_call(:dr_civil_w2, y_val, m_val, d_val, mode_val, s_val))
      elsif status == 1
        raise Date::Error, "invalid date"
      elsif status == 2
        __native_fatal_refusal("unsupported Date.new out-of-domain astronomical year (nth != 0)")
      elsif status == 3
        __native_fatal_refusal("unsupported Date.new invalid start warning")
      else
        __native_fatal_refusal("unsupported Date.new civil computation status")
      end
      self
    end
  RUBY

  CIVIL_FACTORY_STAGE = <<~'RUBY'
    def self.civil(year = -4712, month = 1, mday = 1, start = Date::ITALY, *extra)
      unless extra.empty?
        raise ArgumentError, "wrong number of arguments (given #{4 + extra.size}, expected 0..4)"
      end
      instance = allocate
      instance.__send__(:__native_init_date_civil, year, month, mday, start)
      instance
    end
  RUBY

  INITIALIZE_STAGE = <<~'RUBY'
    def initialize(year = -4712, month = 1, mday = 1, start = Date::ITALY, *extra)
      unless extra.empty?
        raise ArgumentError, "wrong number of arguments (given #{4 + extra.size}, expected 0..4)"
      end
      __native_init_date_civil(year, month, mday, start)
    end
  RUBY

  DATE_CLASS_BODY = <<~RUBY
    class Date
      #{CIVIL_FACTORY_STAGE}

      def year
        __native_call(:dr_year, __native_word_get(:date_w0), __native_word_get(:date_w1), __native_word_get(:date_w2))
      end

      def mon
        __native_call(:dr_mon, __native_word_get(:date_w0), __native_word_get(:date_w1), __native_word_get(:date_w2))
      end
      alias month mon

      def mday
        __native_call(:dr_mday, __native_word_get(:date_w0), __native_word_get(:date_w1), __native_word_get(:date_w2))
      end
      alias day mday

      private
      #{ALLOCATOR_STAGE}
      #{INITIALIZE_STAGE}
      #{INIT_HELPER_STAGE}
    end
  RUBY

  def self.install(registry, prepared:)
    prepared = File.expand_path(prepared)
    manifest = JSON.parse(File.read(File.join(prepared, "runtime.json")))
    raise "unexpected Date runtime role" unless manifest.fetch("role") == EXPECTED_ROLE
    manifest.fetch("inputs").each do |path, sha|
      unless Digest::SHA256.file(File.expand_path(path, __dir__)).hexdigest == sha
        raise "Date runtime producer changed: #{path}"
      end
    end
    manifest.fetch("artifacts").each do |path, sha|
      unless Digest::SHA256.file(File.join(prepared, path)).hexdigest == sha
        raise "Date runtime artifact changed: #{path}"
      end
    end
    profile_path = manifest.fetch("profile_path")
    unless Digest::SHA256.file(profile_path).hexdigest == manifest.fetch("profile_sha256")
      raise "Date runtime profile changed"
    end
    profile = JSON.parse(File.read(profile_path))
    unless profile.fetch("target_version") == manifest.fetch("target_version") &&
        profile.fetch("source_sha256") == manifest.fetch("source_sha256")
      raise "Date runtime profile/source target mismatch"
    end

    library = Indus::Native::Library.new(File.join(prepared, "runtime.dylib"))
    SIGNATURES.each do |name, (arguments, result)|
      registry.bind(name, library: library, symbol: name.to_s, arguments: arguments, result: result)
    end
    registry.root(:date_runtime_guard, allocate: :dr_open, release: :dr_close)
    registry.words(:Date, :date_w0, :date_w1, :date_w2)
    registry.inline_class(:Date, allocator: :__native_allocate_date, stage_source: ALLOCATOR_STAGE,
      helpers: { __native_init_date_civil: INIT_HELPER_STAGE },
      factories: { civil: CIVIL_FACTORY_STAGE },
      initializer_source: INITIALIZE_STAGE)
    manifest
  end
end
