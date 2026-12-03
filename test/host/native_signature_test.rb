require "minitest/autorun"
require_relative "../../lib/indus/native"

class NativeSignatureTest < Minitest::Test
  Native = Indus::Native

  def setup
    @library = Native::Library.new(RUBY_PLATFORM.include?("darwin") ? "/usr/lib/libSystem.B.dylib" : "libc.so.6")
    @registry = Native::Registry.new
  end

  def test_explicit_binding_retains_library_and_freezes_signature
    arguments = [:pointer]
    signature = @registry.bind(:release, library: @library, symbol: "free", arguments: arguments, result: :void)
    arguments << :int32
    assert_same @library, signature.library
    assert_equal [:pointer], signature.arguments
    assert signature.frozen?
    assert signature.arguments.frozen?
    assert_operator signature.address, :>, 0
    assert_same signature, @registry.seal.fetch(:release)
    assert_raises(Native::Error) do
      @registry.bind(:other, library: @library, symbol: "free", arguments: [], result: :void)
    end
  end

  def test_nine_arguments_accepted_but_unsupported_kinds_rejected
    signature = Native::Signature.new(@library, "free", arguments: [:pointer] * 9, result: :int32)
    assert_equal 9, signature.arguments.size
    [[:pointer] * 10, [:callback], [:float], [:varargs], [:string]].each do |arguments|
      assert_raises(Native::Error) do
        Native::Signature.new(@library, "free", arguments: arguments, result: :void)
      end
    end
    assert_raises(Native::Error) { Native::Signature.new(@library, "free", arguments: [], result: :float) }
  end

  def test_missing_binding_and_symbol_fail_loudly
    assert_raises(Native::Error) { @registry.fetch(:missing) }
    assert_raises(Native::Error) do
      @registry.bind(:missing, library: @library, symbol: "indus_nonexistent_native_test_symbol", arguments: [], result: :void)
    end
    assert_raises(Native::Error) { Native::Library.new("") }
    assert_raises(Native::Error) { Native::Library.new("bad\0path") }
  end
end
