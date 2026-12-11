# Explicit bridge-state controls, not an Indus application or crypto compatibility gate.
# Run after prepare_digest.rb: ruby digest_state_test.rb PATH_TO_BRIDGE
require "minitest/autorun"
require "fiddle"
require_relative "digest_adapter"

DIGEST_BRIDGE = ARGV.shift or raise "provide the explicitly prepared bridge path"

class DigestStateTest < Minitest::Test
  POINTER = Fiddle::TYPE_VOIDP
  INTEGER = Fiddle::TYPE_INT
  SIZE = Fiddle::TYPE_SIZE_T

  def setup
    @library = Fiddle.dlopen(DIGEST_BRIDGE)
    @arena = call("arena_new", [], POINTER)
    refute_equal 0, @arena.to_i
    @record = call("record_new", [POINTER], POINTER, @arena)
    refute_equal 0, @record.to_i
  end

  def teardown
    call("arena_free", [POINTER], Fiddle::TYPE_VOID, @arena) if @arena && @arena.to_i != 0
  end

  def test_allocated_uninitialized_record_has_no_readable_context
    assert_uninitialized
  end

  def test_failed_first_lookup_leaves_uninitialized_record
    assert_equal(-1, initialize_digest("NO_SUCH_DIGEST"))
    assert_uninitialized
    assert_operator call("error_count", [POINTER], INTEGER, @record), :>=, 0
  end

  def test_failed_first_provider_init_does_not_publish_context
    # MD4 is registered but unavailable without the legacy provider in this pinned build.
    assert_equal 0, initialize_digest("MD4")
    assert_uninitialized
  end

  def test_failed_lookup_on_initialized_record_preserves_existing_state
    assert_equal 1, initialize_digest("MD5")
    assert_equal 1, update_digest("abc")
    assert_equal(-1, initialize_digest("NO_SUCH_DIGEST"))
    assert_equal 16, call("size", [POINTER], INTEGER, @record)
    pointer = call("name", [POINTER], POINTER, @record)
    refute_equal 0, pointer.to_i
    assert_equal "MD5", pointer.to_s
    output = call("finish", [POINTER], POINTER, @record)
    refute_equal 0, output.to_i
    begin
      assert_equal "900150983cd24fb0d6963f7d28e17f72", output[0, 16].unpack1("H*")
    ensure
      call("clear", [POINTER], Fiddle::TYPE_VOID, @record)
    end
    assert_equal 1, call("reset", [POINTER], INTEGER, @record)
  end

  def test_failed_provider_reinit_mutates_existing_context_without_rollback
    assert_equal 1, initialize_digest("SHA256")
    assert_equal 1, update_digest("abc")
    assert_equal 0, initialize_digest("MD4")
    pointer = call("name", [POINTER], POINTER, @record)
    refute_equal 0, pointer.to_i
    assert_equal "MD4", pointer.to_s
    assert_equal 16, call("size", [POINTER], INTEGER, @record)
    assert_equal 2, call("error_count", [POINTER], INTEGER, @record)
    assert_equal 0, call("finish", [POINTER], POINTER, @record).to_i
    # Finalization can fail without adding an OpenSSL error; do not fabricate one.
    assert_equal 0, call("error_count", [POINTER], INTEGER, @record)
  end

  def test_adapter_checks_state_before_reading_native_name_or_raising_digest_error
    %w(finish update reset digest_length block_length name).each do |method|
      body = OpenSSLDigestAdapter::DIGEST[/^def #{method}\b.*?^end/m]
      refute_nil body
      assert_includes body, 'raise RuntimeError, "Digest CTX wasn\'t initialized!"'
    end
    name = OpenSSLDigestAdapter::DIGEST[/^def name\b.*?^end/m]
    assert_operator name.index("if pointer == 0"), :<, name.index("__indus_digest_c_string(pointer)")
  end

  private
    def call(name, arguments, result, *values)
      Fiddle::Function.new(@library["indus_digest_#{name}"], arguments, result).call(*values)
    end

    def initialize_digest(name)
      call("initialize", [POINTER, POINTER], INTEGER, @record, name)
    end

    def update_digest(input)
      call("update", [POINTER, POINTER, SIZE], INTEGER, @record, input, input.bytesize)
    end

    def assert_uninitialized
      assert_equal(-1, call("size", [POINTER], INTEGER, @record))
      assert_equal(-1, call("block_size", [POINTER], INTEGER, @record))
      assert_equal(-1, call("reset", [POINTER], INTEGER, @record))
      assert_equal(-1, update_digest("abc"))
      assert_equal 0, call("name", [POINTER], POINTER, @record).to_i
      assert_equal 0, call("finish", [POINTER], POINTER, @record).to_i
      call("clear", [POINTER], Fiddle::TYPE_VOID, @record)
    end
end
