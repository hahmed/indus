require "minitest/autorun"
# Load definitions only: no compilation, lowering, or subprocesses.
require_relative "../../lib/indus/ir"
require_relative "../../lib/indus/types"

class BindingMetadataInvariantsTest < Minitest::Test
  def replacement_fixture
    function = Indus::Func.new(:binding_metadata_fixture, 0)
    original = function.entry << Indus::Inst.new(:anew)
    replacement = function.entry << Indus::Inst.new(:anew)
    [function, original, replacement]
  end

  def test_complete_identity_nop_follows_source_without_erasing_other_hints
    function = Indus::Func.new(:identity_metadata_fixture, 1)
    function.ptypes = [[:hash, :sym, :dyn]]
    identity = Indus::Inst.new(:nop, [function.params[0]])
    identity.ty = [:hash, :sym, :int]
    identity.identity_nop = true
    assert_equal [:hash, :sym, :dyn], Indus::Types.infer(function, identity)

    function.ptypes = [:int?]
    identity.ty = :int
    assert_equal :int?, Indus::Types.infer(function, identity)
    narrowed = Indus::Inst.new(:nop, [function.params[0]])
    narrowed.ty = :int
    assert_equal :int, Indus::Types.infer(function, narrowed)
    function.ptypes = [:int]
    reinterpretation = Indus::Inst.new(:nop, [function.params[0]])
    reinterpretation.ty = :sym
    assert_equal :sym, Indus::Types.infer(function, reinterpretation)
  end

  def test_replace_uses_remaps_dormant_nil_index_operands
    function, original, replacement = replacement_fixture
    key = Indus::Inst.new(:const, [0])
    binding = function.entry << Indus::Inst.new(:trap, [])
    binding.nil_index = [:idx, [original, key]]
    function.replace_uses(original, replacement)
    assert_equal :idx, binding.nil_index[0]
    assert_same key, binding.nil_index[1][1]
    assert_same replacement, binding.nil_index[1][0],
      "reopening must not resurrect the pre-conversion receiver"
  end

  def test_replace_uses_remaps_dormant_guard_operands
    function, original, replacement = replacement_fixture
    # guard_narrowing retains original unbox operands, including its type.
    binding = function.entry << Indus::Inst.new(:trap, [])
    binding.guard_narrowing = [original, :str]
    function.replace_uses(original, replacement)
    assert_equal :str, binding.guard_narrowing[1]
    assert_same replacement, binding.guard_narrowing[0],
      "restored unbox must use the replacement executable operand"
  end

  def test_conversion_source_proof_is_not_indiscriminately_rewritten
    function, original, replacement = replacement_fixture
    original.ty = [:arr, :str]
    proof = [original, [:exact, [:arr, :str]]]
    replacement.op = :call
    replacement.args = [:boxing_helper_placeholder, original]
    replacement.assumed = proof
    function.replace_uses(original, replacement)
    # The insertion site deliberately restores this source after replacement.
    replacement.args = [:boxing_helper_placeholder, original]
    assert_same proof, replacement.assumed
    assert_same original, replacement.assumed[0],
      "the conversion proves its source type, not its output type"
    assert_same original, replacement.args[1]
  end

  def fresh_function(name)
    Indus::Func.new(name, 0).tap { |function| function.ptypes = [] }
  end

  def test_freshness_controls
    fresh = fresh_function(:__binding_metadata_fresh)
    array = fresh.entry << Indus::Inst.new(:anew)
    fresh.entry << Indus::Inst.new(:ret, [array])
    assert Indus::Types.fresh_array_result?(fresh)

    cycle = fresh_function(:__binding_metadata_cycle)
    loop_block = cycle.new_block(:loop)
    phi = loop_block.phi
    phi.args = [[loop_block, phi]]
    loop_block << Indus::Inst.new(:ret, [phi])
    refute Indus::Types.fresh_array_result?(cycle)
  end

  def test_all_inputs_need_grounding_even_when_another_input_allocates
    function = fresh_function(:__binding_metadata_joined_returns)
    array = function.entry << Indus::Inst.new(:anew)
    block = function.new_block(:loop)
    seedless = block.phi
    seedless.args = [[block, seedless]]
    joined = block.phi
    joined.args = [[function.entry, array], [block, seedless]]
    block << Indus::Inst.new(:ret, [joined])
    refute Indus::Types.fresh_array_result?(function)
    seedless.args = []
    refute Indus::Types.fresh_array_result?(function)
  end

  def test_seeded_mutual_cycle_and_shared_returns_are_fresh
    function = fresh_function(:__binding_metadata_seeded)
    array = function.entry << Indus::Inst.new(:anew)
    block = function.new_block(:loop)
    first = block.phi
    second = block.phi
    identity = block << Indus::Inst.new(:nop, [second])
    stored = block << Indus::Inst.new(:aset, [identity, Indus::Inst.new(:const, [0]), Indus::Inst.new(:const, [1])])
    first.args = [[function.entry, array], [block, stored]]
    second.args = [[block, first]]
    block << Indus::Inst.new(:ret, [first])
    block << Indus::Inst.new(:ret, [second])
    assert Indus::Types.fresh_array_result?(function)
  end

  def test_nested_calls_cannot_seed_their_own_recursion
    child = fresh_function(:__binding_metadata_child)
    array = child.entry << Indus::Inst.new(:anew)
    child.entry << Indus::Inst.new(:ret, [array])
    caller = fresh_function(:__binding_metadata_caller)
    call = caller.entry << Indus::Inst.new(:call, [child])
    caller.entry << Indus::Inst.new(:ret, [call])
    assert Indus::Types.fresh_array_result?(caller)
    child.entry.insts.clear
    recursive = child.entry << Indus::Inst.new(:call, [child])
    child.entry << Indus::Inst.new(:ret, [recursive])
    refute Indus::Types.fresh_array_result?(caller)
  end

  def test_each_return_needs_its_own_allocation_grounding
    [false, true].each do |cycle_first|
      function = fresh_function(:__binding_metadata_mixed_returns)
      allocation_block = function.new_block(:allocation)
      array = allocation_block << Indus::Inst.new(:anew)
      allocation_block << Indus::Inst.new(:ret, [array])
      loop_block = function.new_block(:loop)
      phi = loop_block.phi
      phi.args = [[loop_block, phi]]
      loop_block << Indus::Inst.new(:ret, [phi])
      function.blocks.replace([function.entry, loop_block, allocation_block]) if cycle_first
      refute Indus::Types.fresh_array_result?(function),
        "an unrelated allocating return must not ground a self-only phi"
    end
  end
end
