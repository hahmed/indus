require "minitest/autorun"
require_relative "../../lib/indus"

class ByteScratchTest < Minitest::Test
  def emit_byte(op, operands)
    asm = Indus::Asm.new
    generator = Indus::Codegen.new(asm)
    function = Indus::Func.new(:bytes, 0)
    generator.instance_variable_set(:@f, function)
    generator.instance_variable_set(:@spill_base, 0)
    instruction = Indus::Inst.new(op, operands)
    instruction.reg = 12
    instruction.ty = :int
    function.blocks.first << instruction
    generator.block(function.blocks.first)
    asm.words
  end

  def word(reg: nil, slot: nil, constant: 0)
    Indus::Inst.new(:const, [constant]).tap do |value|
      value.ty = :int
      value.reg = reg
      value.slot = slot
    end
  end

  def test_literal_byte_does_not_clobber_allocated_base_register
    words = emit_byte(:rawst8, [word(reg: 10), word, word(constant: 123)])
    assert_equal 0x38206800 | (9 << 16) | (10 << 5) | 17, words.last
    assert_equal 0xD2800000 | (123 << 5) | 17, words[-2]
  end

  def test_spilled_base_and_index_use_independent_scratch_registers
    words = emit_byte(:rawld8, [word(slot: 0), word(slot: 1)])
    assert_equal [0xF94007E9, 0xF94003E8, 0x38606800 | (9 << 16) | (8 << 5) | 12], words
    words = emit_byte(:rawst8, [word(slot: 0), word(slot: 1), word(slot: 2)])
    assert_equal [0xF94003E8, 0xF94007E9, 0xF9400BF1, 0x38206800 | (9 << 16) | (8 << 5) | 17], words
  end
end
