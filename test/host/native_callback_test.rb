require "minitest/autorun"
require "tmpdir"
require_relative "../../lib/indus"

class NativeCallbackTest < Minitest::Test
  def test_c_calls_closed_leaves_with_signed_and_wide_arguments
    Dir.mktmpdir("indus-callback") do |dir|
      source = File.join(dir, "callback.c")
      path = File.join(dir, "callback.dylib")
      File.write(source, <<~C)
        #include <stdint.h>
        int call_verify(int (*callback)(int, void *), int ok) {
          return callback(ok, (void *)(uintptr_t)123);
        }
        uintptr_t call_eighth(uintptr_t (*callback)(uintptr_t, uintptr_t, uintptr_t, uintptr_t,
                                                   uintptr_t, uintptr_t, uintptr_t, uintptr_t), uintptr_t value) {
          return callback(1, 2, 3, 4, 5, 6, 7, value);
        }
      C
      flags = RUBY_PLATFORM.include?("darwin") ? ["-dynamiclib"] : ["-shared", "-fPIC"]
      assert system("clang", *flags, source, "-o", path)
      library = Indus::Native::Library.new(path)
      bindings = Indus::Native::Registry.new
      bindings.passthrough(:verify, arguments: [:int32, :pointer], result: :int32)
      bindings.passthrough(:eighth, arguments: [:size_t] * 8, result: :size_t, argument: 7)
      bindings.bind(:verify, library: library, symbol: "call_verify", arguments: [:pointer, :int32], result: :int32)
      bindings.bind(:eighth, library: library, symbol: "call_eighth", arguments: [:pointer, :size_t], result: :size_t)
      unit = Indus.compile(<<~RUBY, native: bindings)
        callback = __native_callback(:verify)
        20.times do
          GC.start
          raise "zero" unless __native_call(:verify, callback, 0) == 0
          raise "one" unless __native_call(:verify, callback, 1) == 1
          raise "negative" unless __native_call(:verify, callback, -42) == -42
          raise "wide eighth argument" unless __native_call(:eighth, __native_callback(:eighth), 81985529216486887) == 81985529216486887
        end
        0
      RUBY
      assert_equal 0, Indus::Metal.run(unit)
    end
  end

  def test_invalid_descriptors_refuse
    [
      { arguments: [], result: :int32 },
      { arguments: [:int32] * 9, result: :int32 },
      { arguments: [:float], result: :float },
      { arguments: [:pointer], result: :int32 },
      { arguments: [:int32], result: :int32, argument: -1 },
      { arguments: [:int32], result: :int32, argument: 1 },
    ].each do |options|
      assert_raises(Indus::Native::Error) { Indus::Native::Registry.new.passthrough(:test, **options) }
    end
  end

  def test_oversized_callback_unit_refuses_before_execution
    bindings = Indus::Native::Registry.new
    bindings.passthrough(:verify, arguments: [:int32, :pointer], result: :int32)
    source = "puts #{('x' * (1 << 20)).dump}"
    error = assert_raises(Indus::Native::Error) { Indus.compile(source, native: bindings) }
    assert_match(/ADR range/, error.message)
  end

  def test_invalid_uses_refuse
    ["__native_callback(:missing)", "__native_callback(:verify, 1)", "__native_callback(:verify) {}"].each do |source|
      bindings = Indus::Native::Registry.new
      bindings.passthrough(:verify, arguments: [:int32, :pointer], result: :int32)
      assert_raises(StandardError) { Indus.compile(source, native: bindings) }
    end
    assert_raises(RuntimeError) { Indus.compile("__native_callback(:verify)") }
  end
end
