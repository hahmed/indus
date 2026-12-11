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

  def registry(check: nil, factory: "indus_arena_member")
    Indus::Native::Registry.new.tap do |bindings|
      bindings.bind(:arena, library: @library, symbol: "indus_arena_new", arguments: [], result: :pointer)
      bindings.bind(:release, library: @library, symbol: "indus_arena_free", arguments: [:pointer], result: :void)
      bindings.bind(:member, library: @library, symbol: factory, arguments: [:pointer], result: :pointer)
      bindings.bind(:set, library: @library, symbol: "indus_member_set", arguments: [:pointer, :size_t], result: :void)
      bindings.bind(:get, library: @library, symbol: "indus_member_get", arguments: [:pointer], result: :size_t)
      bindings.root(:objects, allocate: :arena, release: :release)
      bindings.words(:ArenaFixture, :address)
      bindings.arena_class(:ArenaFixture, root: :objects, allocate: :member, word: :address, check: check)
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
end
