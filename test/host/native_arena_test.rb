require "minitest/autorun"
require "tmpdir"
require "open3"
require_relative "../../lib/indus"

class NativeArenaTest < Minitest::Test
  def setup
    @directory = Dir.mktmpdir("indus-native-arena")
    source = File.expand_path("../../experiments/openssl-boundary/abi.c", __dir__)
    path = File.join(@directory, "arena.dylib")
    output, status = Open3.capture2e("clang", "-dynamiclib", source, "-o", path)
    raise output unless status.success?
    @library = Indus::Native::Library.new(path)
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def registry(check: nil, factory: "indus_arena_member", reclaim: false)
    Indus::Native::Registry.new.tap do |bindings|
      bindings.bind(:arena, library: @library, symbol: "indus_arena_new", arguments: [], result: :pointer)
      bindings.bind(:release, library: @library, symbol: "indus_arena_free", arguments: [:pointer], result: :void)
      bindings.bind(:member, library: @library, symbol: factory, arguments: [:pointer], result: :pointer)
      bindings.bind(:set, library: @library, symbol: "indus_member_set", arguments: [:pointer, :size_t], result: :void)
      bindings.bind(:get, library: @library, symbol: "indus_member_get", arguments: [:pointer], result: :size_t)
      bindings.bind(:live_members, library: @library, symbol: "indus_arena_members", arguments: [], result: :int32)
      bindings.bind(:swept_members, library: @library, symbol: "indus_arena_swept", arguments: [], result: :int32)
      bindings.bind(:peak_members, library: @library, symbol: "indus_arena_peak", arguments: [], result: :int32)
      bindings.bind(:stale_rejects, library: @library, symbol: "indus_arena_stale_rejects", arguments: [], result: :int32)
      bindings.root(:objects, allocate: :arena, release: :release)
      bindings.words(:ArenaFixture, :address)
      if reclaim
        bindings.bind(:mark, library: @library, symbol: "indus_arena_mark", arguments: [:pointer, :pointer, :size_t], result: :void)
        bindings.bind(:sweep, library: @library, symbol: "indus_arena_sweep", arguments: [:pointer, :size_t], result: :void)
        bindings.bind(:pressure, library: @library, symbol: "indus_arena_pressure", arguments: [:pointer], result: :size_t)
        bindings.arena_class(:ArenaFixture, root: :objects, allocate: :member, word: :address, check: check,
          mark: :mark, sweep: :sweep, pressure: :pressure)
      else
        bindings.arena_class(:ArenaFixture, root: :objects, allocate: :member, word: :address, check: check)
      end
    end
  end

  def source(bindings)
    <<~RUBY
      class ArenaFixture
        private
        #{bindings.arena_stage_source(:ArenaFixture)}
        def initialize(value)
          __native_call(:set, __native_word_get(:address), value)
        end
        public
        def value
          __native_call(:get, __native_word_get(:address))
        end
      end
    RUBY
  end

  def counter(name)
    Fiddle::Function.new(@library.symbol(name), [], Fiddle::TYPE_INT).call
  end

  def test_explicit_arena_permits_independent_helper_loop_objects_and_releases_once
    bindings = registry
    program = source(bindings) + <<~RUBY
      class ArenaChild < ArenaFixture; end
      def make(value); ArenaFixture.new(value); end
      child = ArenaChild.new(11)
      raise "child state" unless child.value == 11
      first = make(7)
      second = make(9)
      3.times { |i| raise "loop value" unless make(i).value == i; GC.start }
      raise "first aliased" unless first.value == 7
      raise "second aliased" unless second.value == 9
      0
    RUBY
    assert_equal 0, Indus::Metal.run(Indus.compile(program, native: bindings))
    assert_equal 0, counter("indus_arena_members")
    assert_equal 1, counter("indus_arena_releases")
  end

  def test_ruby_mixin_on_opaque_base_dispatches_to_allocated_descendant
    bindings = registry
    bindings.imported_class(:OpaqueMixinParent, allocator: nil)
    prefix = <<~RUBY
      module NativeMixinProtocol
        def value
          __native_unavailable("abstract native value")
        end
        def read_value
          value + 1
        end
        def unsupported
          __native_unavailable("mixin operation unsupported")
        end
      end
      class OpaqueMixinParent
        include NativeMixinProtocol
      end
    RUBY
    body = source(bindings).sub("class ArenaFixture\n", "class ArenaFixture < OpaqueMixinParent\n")
    program = prefix + body + <<~RUBY
      class ArenaProtocolChild < ArenaFixture
        def value
          super + 10
        end
      end
      raise "mixin dispatch" unless ArenaFixture.new(7).read_value == 8
      raise "implicit self dispatch" unless ArenaProtocolChild.new(7).read_value == 18
      0
    RUBY
    assert_equal 0, Indus::Metal.run(Indus.compile(program, native: bindings))
    assert_equal 1, counter("indus_arena_releases")

    opaque = prefix + body + "OpaqueMixinParent.new.read_value"
    opaque_bindings = registry
    opaque_bindings.imported_class(:OpaqueMixinParent, allocator: nil)
    error = assert_raises(Indus::Native::Error) { Indus.compile(opaque, native: opaque_bindings) }
    assert_includes error.message, "native allocation unavailable"
    unsupported = prefix + body + "ArenaFixture.new(7).unsupported"
    unsupported_bindings = registry
    unsupported_bindings.imported_class(:OpaqueMixinParent, allocator: nil)
    error = assert_raises(Indus::RequireError) { Indus.compile(unsupported, native: unsupported_bindings) }
    assert_includes error.message, "mixin operation unsupported"
  end

  def test_arena_cleanup_after_rescued_initialization_failure
    bindings = registry
    program = source(bindings).sub('__native_call(:set, __native_word_get(:address), value)', 'raise "initialization failed"') + <<~RUBY
      begin
        ArenaFixture.new(7)
      rescue RuntimeError
      end
      0
    RUBY
    assert_equal 0, Indus::Metal.run(Indus.compile(program, native: bindings))
    assert_equal 0, counter("indus_arena_members")
    assert_equal 1, counter("indus_arena_releases")
  end

  def test_arena_stage_cannot_be_replaced_with_a_same_named_ruby_body
    bindings = registry
    program = source(bindings).sub('address = __native_call(:member, __native_root_address(:objects))', 'address = 42') + 'ArenaFixture.new(7)'
    error = assert_raises(Indus::Native::Error) { Indus.compile(program, native: bindings) }
    assert_includes error.message, "arena allocation stage replaced"
  end

  def test_subclass_cannot_redeclare_the_root_allocation_stage
    bindings = registry
    program = source(bindings) + "class ArenaChild < ArenaFixture; #{bindings.arena_stage_source(:ArenaFixture)}; end; ArenaChild.new(7)"
    error = assert_raises(Indus::Native::Error) { Indus.compile(program, native: bindings) }
    assert_includes error.message, "allocation method replaced"
  end

  def test_allocation_check_captures_failure_before_null_fallback_and_native_word_store
    bindings = registry(check: :__native_check_allocation, factory: "indus_null_member")
    stage = bindings.arena_stage_source(:ArenaFixture)
    assert_operator stage.index("__native_check_allocation("), :<, stage.index('raise "native arena allocation failed"')
    assert_operator stage.index("__native_check_allocation("), :<, stage.index("__native_word_set(")
    checker = <<~RUBY
      def __native_check_allocation(root)
        raise ArgumentError, "recorded factory exception"
      end
    RUBY
    program = source(bindings).sub("def initialize(value)", checker + "def initialize(value)") + <<~RUBY
      begin
        ArenaFixture.new(7)
        raise "dummy object escaped"
      rescue ArgumentError => error
        raise "lost factory error" unless error.message == "recorded factory exception"
      end
      0
    RUBY
    assert_equal 0, Indus::Metal.run(Indus.compile(program, native: bindings))
    assert_equal 0, counter("indus_arena_members")
    assert_equal 1, counter("indus_arena_releases")
  end

  def test_allocation_check_is_not_an_arbitrary_ruby_method_name
    bindings = registry
    error = assert_raises(Indus::Native::Error) do
      bindings.arena_class(:AnotherFixture, root: :objects, allocate: :member, word: :address, check: :ordinary_method)
    end
    assert_includes error.message, "reserved method Symbol"
  end

  def test_factory_abi_and_root_identity_are_not_pointer_type_guesses
    bindings = registry
    bindings.bind(:wrong, library: @library, symbol: "indus_word", arguments: [:size_t], result: :size_t)
    assert_raises(Indus::Native::Error) { bindings.arena_class(:Wrong, root: :objects, allocate: :wrong, word: :address) }
    assert_raises(Indus::Native::Error) { bindings.arena_class(:Missing, root: :missing, allocate: :member, word: :address) }
  end

  def test_gc_reclamation_sweeps_unreachable_and_preserves_aliases_subclasses_and_dyn_containers
    bindings = registry(reclaim: true)
    program = source(bindings) + <<~RUBY
      class ArenaChild < ArenaFixture; end
      def churn(n)
        i = 0
        while i < n
          raise "temp" unless ArenaFixture.new(i).value == i
          i += 1
        end
      end
      first = ArenaFixture.new(101)
      alias_ref = first
      child = ArenaChild.new(202)
      dyn_arr = [ArenaFixture.new(303), "keep"]
      churn(60)
      Array.new(100000, 1)
      GC.start
      live = __native_call(:live_members)
      swept = __native_call(:swept_members)
      raise "did not sweep unreachable members" unless swept == 60
      raise "live count wrong" unless live == 3
      raise "alias corrupted after move" unless alias_ref.value == 101
      raise "child corrupted after move" unless child.value == 202
      el = dyn_arr[0]
      raise "dyn container element corrupted" unless el.is_a?(ArenaFixture) && el.value == 303
      0
    RUBY
    assert_equal 0, Indus::Metal.run(Indus.compile(program, native: bindings))
    assert_equal 0, counter("indus_arena_members")
    assert_equal 1, counter("indus_arena_releases")
    assert_operator counter("indus_arena_swept"), :>=, 55
  end

  def test_gc_reclamation_sweeps_failed_initialization_members
    bindings = registry(reclaim: true)
    program = source(bindings).sub('__native_call(:set, __native_word_get(:address), value)', 'raise "init failed"') + <<~RUBY
      def try_fail
        begin
          ArenaFixture.new(7)
        rescue RuntimeError
        end
      end
      i = 0
      while i < 40
        try_fail
        i += 1
      end
      GC.start
      raise "failed init members not swept" unless __native_call(:swept_members) >= 35
      raise "too many live after failed init" unless __native_call(:live_members) <= 2
      0
    RUBY
    assert_equal 0, Indus::Metal.run(Indus.compile(program, native: bindings))
    assert_equal 0, counter("indus_arena_members")
    assert_equal 1, counter("indus_arena_releases")
  end

  def test_gc_reclamation_pressure_bounds_non_escaping_loop_without_manual_gc
    bindings = registry(reclaim: true)
    program = source(bindings) + <<~RUBY
      i = 0
      while i < 200
        raise "mismatch" unless ArenaFixture.new(i).value == i
        i += 1
      end
      raise "peak exceeded pressure bound" unless __native_call(:peak_members) <= 32
      raise "pressure did not trigger sweep" unless __native_call(:swept_members) >= 180
      0
    RUBY
    assert_equal 0, Indus::Metal.run(Indus.compile(program, native: bindings))
    assert_equal 0, counter("indus_arena_members")
    assert_equal 1, counter("indus_arena_releases")
    assert_operator counter("indus_arena_peak"), :<=, 32
    assert_operator counter("indus_arena_swept"), :>=, 180
  end

  def test_recycled_slot_generation_rejects_stale_id
    bindings = registry(reclaim: true)
    extra = <<~RUBY
      def raw_handle
        __native_word_get(:address)
      end
    RUBY
    program = source(bindings).sub("def value\n", extra + "def value\n") + <<~RUBY
      def make_handle(v)
        ArenaFixture.new(v).raw_handle
      end
      stale = make_handle(42)
      GC.start
      fresh = ArenaFixture.new(99)
      raise "generation did not advance on slot recycle" if fresh.raw_handle == stale
      raise "stale handle was not rejected" unless __native_call(:get, stale) == -1
      raise "stale reject counter did not increment" unless __native_call(:stale_rejects) >= 1
      raise "fresh handle corrupted" unless fresh.value == 99
      0
    RUBY
    assert_equal 0, Indus::Metal.run(Indus.compile(program, native: bindings))
    assert_equal 0, counter("indus_arena_members")
    assert_equal 1, counter("indus_arena_releases")
  end

  def test_user_gc_prefixed_function_cannot_invoke_private_gc_native_call
    error = assert_raises(RuntimeError) do
      Indus.compile("def __gc_pwn; __gc_native_call(0, 0, 0, 0); end; __gc_pwn")
    end
    assert_includes error.message, "reserved GC intrinsic"
  end

  def test_allocate_only_admits_registered_arena_classes
    bindings = registry(reclaim: true)
    bindings.imported_class(:OpaqueNonArena, allocator: nil)
    program = source(bindings) + <<~RUBY
      class OpaqueNonArena; end
      OpaqueNonArena.allocate
    RUBY
    assert_raises(StandardError) { Indus.compile(program, native: bindings) }
    rational_program = <<~RUBY
      rescued = false
      begin
        Rational.allocate
      rescue NoMethodError
        rescued = true
      end
      raise "Rational.allocate was not refused" unless rescued
      0
    RUBY
    assert_equal 0, Indus::Metal.run(Indus.compile(rational_program))
  end

  def test_arena_mark_and_sweep_contract_validation
    bindings = Indus::Native::Registry.new
    bindings.bind(:arena, library: @library, symbol: "indus_arena_new", arguments: [], result: :pointer)
    bindings.bind(:release, library: @library, symbol: "indus_arena_free", arguments: [:pointer], result: :void)
    bindings.bind(:member, library: @library, symbol: "indus_arena_member", arguments: [:pointer], result: :pointer)
    bindings.bind(:mark, library: @library, symbol: "indus_arena_mark", arguments: [:pointer, :pointer, :size_t], result: :void)
    bindings.bind(:sweep, library: @library, symbol: "indus_arena_sweep", arguments: [:pointer, :size_t], result: :void)
    bindings.bind(:pressure, library: @library, symbol: "indus_arena_pressure", arguments: [:pointer], result: :size_t)
    bindings.bind(:wrong, library: @library, symbol: "indus_word", arguments: [:size_t], result: :size_t)
    bindings.root(:objects, allocate: :arena, release: :release)
    assert_raises(Indus::Native::Error) { bindings.arena_class(:HalfA, root: :objects, allocate: :member, word: :address, mark: :mark) }
    assert_raises(Indus::Native::Error) { bindings.arena_class(:HalfB, root: :objects, allocate: :member, word: :address, sweep: :sweep) }
    assert_raises(Indus::Native::Error) { bindings.arena_class(:HalfC, root: :objects, allocate: :member, word: :address, mark: :mark, sweep: :sweep) }
    assert_raises(Indus::Native::Error) { bindings.arena_class(:HalfD, root: :objects, allocate: :member, word: :address, pressure: :pressure) }
    assert_raises(Indus::Native::Error) { bindings.arena_class(:BadMark, root: :objects, allocate: :member, word: :address, mark: :wrong, sweep: :sweep, pressure: :pressure) }
    assert_raises(Indus::Native::Error) { bindings.arena_class(:BadSweep, root: :objects, allocate: :member, word: :address, mark: :mark, sweep: :wrong, pressure: :pressure) }
    assert_raises(Indus::Native::Error) { bindings.arena_class(:BadPressure, root: :objects, allocate: :member, word: :address, mark: :mark, sweep: :sweep, pressure: :wrong) }
  end
end
