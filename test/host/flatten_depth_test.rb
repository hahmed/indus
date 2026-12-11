require "minitest/autorun"
require_relative "../../lib/indus"

class FlattenDepthTest < Minitest::Test
  def test_explicit_depth_remains_a_two_argument_call
    unit = Indus.compile(File.read(File.expand_path("../programs/flatten_explicit_depth.rb", __dir__)))
    calls = unit.funcs.flat_map(&:all).select { _1.op == :call && _1.args.first.name.to_s.start_with?("__arr_flatten1") }
    refute_empty calls
    calls.each do |call|
      assert_equal 2, call.args.first.params.size
      assert_equal 3, call.args.size
    end
    refute unit.funcs.any? { _1.name.to_s.start_with?("__arr_flatten_nested") }
  end

  def test_original_hash_failure_preserves_depth
    source = File.read(File.expand_path("../programs/hash_bang_statements.rb", __dir__))
    unit = Indus.compile(source)
    function = unit.funcs.find { _1.name.to_s.start_with?("__hash_flatten1") }
    call = function.all.find { _1.op == :call && _1.args.first.name.to_s.start_with?("__arr_flatten1") }
    assert call
    assert_same function.params[1], call.args[2]
  end

  def test_unlimited_flatten_still_compiles_without_a_depth_argument
    unit = Indus.compile("p [[1], [2]].flatten")
    refute unit.funcs.any? { _1.name.to_s.start_with?("__arr_flatten1") }
  end
end
