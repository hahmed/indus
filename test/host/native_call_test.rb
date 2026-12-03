require "minitest/autorun"
require "tmpdir"
require_relative "../../lib/indus"

class NativeCallTest < Minitest::Test
  def registry
    library = Indus::Native::Library.new(RUBY_PLATFORM.include?("darwin") ? "/usr/lib/libSystem.B.dylib" : "libc.so.6")
    registry = Indus::Native::Registry.new
    registry.bind(:abs, library: library, symbol: "abs", arguments: [:int32], result: :int32)
    registry
  end

  def test_refusals
    assert_raises(Indus::Native::Error) { Indus.compile("0", native: registry, standalone: :linux) }
    assert_raises(RuntimeError) { Indus.compile("__native_call(:abs, 1)") }
    error = assert_raises(RuntimeError) { Indus.compile('__native_call(:abs, "managed")', native: registry) }
    assert_match(/exactly :int/, error.message)
    assert_raises(RuntimeError) { Indus.compile("__native_call(:abs)", native: registry) }
    assert_raises(RuntimeError) { Indus.compile("__native_call(:abs, 1) {}", native: registry) }
  end

  def test_registers_stack_signed_results_and_effects
    Dir.mktmpdir("indus-native-test") do |dir|
      library_path = File.join(dir, "abi.dylib")
      source = File.expand_path("../../experiments/openssl-boundary/abi.c", __dir__)
      flags = RUBY_PLATFORM.include?("darwin") ? ["-dynamiclib"] : ["-shared", "-fPIC"]
      assert system("clang", *flags, source, "-o", library_path)
      library = Indus::Native::Library.new(library_path)
      bindings = Indus::Native::Registry.new
      bindings.bind(:nine, library: library, symbol: "indus_nine", arguments: [:int32, :size_t] * 4 + [:int32], result: :int32)
      bindings.bind(:negative, library: library, symbol: "indus_negative", arguments: [], result: :int32)
      unit = Indus.compile(<<~RUBY, native: bindings)
        value = __native_call(:nine, 1, 2, 3, 4, 5, 6, 7, 8, 9)
        raise "stack/register arguments" unless value == 285
        raise "signed result" unless __native_call(:negative) == -42
        0
      RUBY
      GC.start
      assert_equal 0, Indus::Metal.run(unit)
    end
  end
end
