require "minitest/autorun"
require_relative "../../lib/indus/asm"

class GlobalLayoutTest < Minitest::Test
  def test_extent_literal_is_finalized_after_late_global_slots
    asm = Indus::Asm.new
    label = asm.globals_size_literal
    asm.ldr_lit(0, label)
    assert_equal 4096, asm.globals_bytes
    asm.global(:"late_#{asm.globals.size}") while asm.globals.size < 1157
    assert_equal 9256, asm.globals.size * 8
    code = asm.resolve!
    assert_equal 12288, asm.globals_capacity
    assert_equal 12288, code.byteslice(asm.labels.fetch(label) * 4, 8).unpack1("Q")
  end

  def test_resident_map_can_use_padding_but_cannot_expand_into_live_heap
    parent = Indus::Asm.new
    parent.global(:"late_#{parent.globals.size}") while parent.globals.size < 1157
    parent.resolve!
    child = Indus::Asm.new
    child.instance_variable_set(:@globals, parent.globals)
    child.globals_capacity = parent.globals_capacity
    assert_equal 0, child.global(:__write_fn)
    child.global(:"padding_#{child.globals.size}") while child.globals.size < 1536
    assert_equal 12288, child.globals_bytes
    error = assert_raises(RuntimeError) { child.global(:overflow) }
    assert_includes error.message, "runtime global storage exhausted"
    refute parent.globals.key?(:overflow)
    assert_equal 4096, Indus::Asm.new.globals_bytes
  end
end
