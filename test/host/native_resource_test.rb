require "minitest/autorun"
require "tmpdir"
require_relative "../../lib/indus"

class NativeResourceTest < Minitest::Test
  def setup
    @directory = Dir.mktmpdir("indus-native-resource")
    path = File.join(@directory, "abi.dylib")
    fixture = File.expand_path("../../experiments/openssl-boundary/abi.c", __dir__)
    flags = RUBY_PLATFORM.include?("darwin") ? ["-dynamiclib"] : ["-shared", "-fPIC"]
    raise "fixture compilation failed" unless system("clang", *flags, fixture, "-o", path)
    @library = Indus::Native::Library.new(path)
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def registry
    bindings = Indus::Native::Registry.new
    {
      reset: [[:int32], :void], alloc: [[:size_t], :pointer],
      release: [[:pointer], :void], live: [[], :int32],
      invalid_frees: [[], :int32], tick: [[], :void],
      ticks: [[], :int32], word: [[:size_t], :size_t],
    }.each do |name, (arguments, result)|
      bindings.bind(name, library: @library, symbol: "indus_#{name}", arguments: arguments, result: result)
    end
    bindings
  end

  def test_allocation_failures_unwind_without_leaks_or_double_release
    (1..4).each do |failure|
      source = <<~RUBY
        __native_call(:reset, #{failure})
        failed = false
        begin
          first = __native_call(:alloc, 32)
          raise "allocation" if first == 0
          begin
            second = __native_call(:alloc, 32)
            raise "allocation" if second == 0
            begin
              third = __native_call(:alloc, 32)
              raise "allocation" if third == 0
              begin
                GC.start
              ensure
                __native_call(:release, third)
              end
            ensure
              __native_call(:release, second)
            end
          ensure
            __native_call(:release, first)
          end
        rescue RuntimeError
          failed = true
        end
        raise "unexpected failure status" unless failed == #{failure < 4}
        raise "leaked allocation" unless __native_call(:live) == 0
        raise "double release" unless __native_call(:invalid_frees) == 0
        0
      RUBY
      assert_equal 0, Indus::Metal.run(Indus.compile(source, native: registry)), "failure point #{failure}"
    end
  end

  def test_managed_roots_and_native_buffers_survive_repeated_collections
    unit = Indus.compile(<<~RUBY, native: registry)
      __native_call(:reset, 0)
      pointer = __native_call(:alloc, 64)
      raise "allocation" if pointer == 0
      begin
        __st8(pointer, 0, 123)
        roots = []
        100.times { |i| roots << i.to_s }
        30.times do
          garbage = []
          1000.times { |i| garbage << ("pressure-" + i.to_s) }
          __native_call(:tick)
          GC.start
          raise "native buffer changed" unless __ld8(pointer, 0) == 123
          raise "managed root changed" unless roots[99] == "99"
        end
        raise "lost effects" unless __native_call(:ticks) == 30
      ensure
        __native_call(:release, pointer)
      end
      raise "leaked allocation" unless __native_call(:live) == 0
      raise "double release" unless __native_call(:invalid_frees) == 0
      0
    RUBY
    assert_equal 0, Indus::Metal.run(unit)
  end

  def test_constant_rooted_owner_survives_collection_and_releases_once
    unit = Indus.compile(<<~RUBY, native: registry)
      class NativeOwner
        def initialize
          __native_call(:reset, 0)
          @pointer = __native_call(:alloc, 64)
          raise "allocation" if @pointer == 0
          __st8(@pointer, 0, 123)
        end

        def value
          __ld8(@pointer, 0)
        end

        def close
          if @pointer != 0
            __native_call(:release, @pointer)
            @pointer = 0
          end
        end
      end

      module RetainedNative
        DEFAULT_OWNER = NativeOwner.new
      end

      begin
        30.times do
          garbage = []
          1000.times { |i| garbage << ("pressure-" + i.to_s) }
          GC.start
          raise "native field changed" unless RetainedNative::DEFAULT_OWNER.value == 123
          raise "premature release" unless __native_call(:live) == 1
        end
      ensure
        RetainedNative::DEFAULT_OWNER.close
        RetainedNative::DEFAULT_OWNER.close
      end
      raise "leaked allocation" unless __native_call(:live) == 0
      raise "double release" unless __native_call(:invalid_frees) == 0
      0
    RUBY
    assert_equal 0, Indus::Metal.run(unit)
  end

  def test_constructor_and_caller_failures_release_owned_handles
    (0..3).each do |failure|
      unit = Indus.compile(<<~RUBY, native: registry)
        class FailableNativeOwner
          def initialize(failure)
            __native_call(:reset, failure == 1 ? 1 : 0)
            @pointer = 0
            begin
              @pointer = __native_call(:alloc, 64)
              raise "allocation failed" if @pointer == 0
              GC.start
              raise "constructor setup failed" if failure == 2
            rescue RuntimeError => error
              close
              raise error
            end
          end

          def close
            if @pointer != 0
              __native_call(:release, @pointer)
              @pointer = 0
            end
          end
        end

        def use_native_owner(failure)
          owner = FailableNativeOwner.new(failure)
          begin
            GC.start
            raise "caller setup failed" if failure == 3
          ensure
            owner.close
            owner.close
          end
        end

        failed = false
        begin
          use_native_owner(#{failure})
        rescue RuntimeError => error
          failed = true
          expected = "allocation failed"
          expected = "constructor setup failed" if #{failure} == 2
          expected = "caller setup failed" if #{failure} == 3
          raise "exception changed" unless error.message == expected
        end
        raise "wrong failure status" unless failed == #{failure != 0}
        raise "leaked handle" unless __native_call(:live) == 0
        raise "invalid release" unless __native_call(:invalid_frees) == 0
        0
      RUBY
      assert_equal 0, Indus::Metal.run(unit), "failure point #{failure}"
    end
  end

  def test_run_root_is_released_after_normal_return
    bindings = registry
    bindings.root(:buffer, allocate: :alloc, release: :release)
    unit = Indus.compile(<<~RUBY, native: bindings)
      __native_call(:reset, 0)
      pointer = __native_root_allocate(:buffer, 64)
      raise "allocation" if pointer == 0
      __st8(pointer, 0, 123)
      GC.start
      raise "native contents" unless __ld8(pointer, 0) == 123
      0
    RUBY
    2.times do
      assert_equal 0, Indus::Metal.run(unit)
      live = Fiddle::Function.new(@library.symbol("indus_live"), [], Fiddle::TYPE_INT)
      invalid = Fiddle::Function.new(@library.symbol("indus_invalid_frees"), [], Fiddle::TYPE_INT)
      assert_equal 0, live.call
      assert_equal 0, invalid.call
    end
  end

  def test_unused_calls_remain_effectful_and_raw_word_edges_survive
    unit = Indus.compile(<<~RUBY, native: registry)
      __native_call(:reset, 0)
      7.times { __native_call(:tick) }
      raise "discarded native effects" unless __native_call(:ticks) == 7
      raise "void result" unless __native_call(:tick) == 0
      raise "void call effect" unless __native_call(:ticks) == 8
      raise "zero word" unless __native_call(:word, 0) == 0
      raise "high word bits" unless __native_call(:word, -1) == -1
      raise "signed maximum" unless __native_call(:word, 9223372036854775807) == 9223372036854775807
      0
    RUBY
    GC.start
    assert_equal 0, Indus::Metal.run(unit)
  end
end
