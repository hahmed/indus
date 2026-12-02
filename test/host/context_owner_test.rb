require "minitest/autorun"

class ContextOwnerMemory
  class_eval File.read(File.expand_path("../../lib/indus/rt/context.rb", __dir__))
  attr_reader :memory, :unmapped, :guards, :registered
  attr_accessor :fail_guard
  def initialize
    @memory = Hash.new(0)
    @unmapped, @guards, @registered = [], [], []
    @next = 65536
  end
  def __mmap(size)
    address = @next
    @next += ((size + 65535) / 65536) * 65536
    address
  end
  def __munmap(address, size) = @unmapped << [address, size]
  def __sys_mprotect(address, size, flags)
    @guards << [address, size, flags]
    @guards.size == @fail_guard ? -1 : 0
  end
  def __st(address, value) = @memory[address] = value
  def __ld(address) = @memory[address]
  def __gbase = 5000
  def __context_bootstrap = 9000
  def __gc_stack_add(record, fp) = @registered << record
  def __gc_stack_remove(record) = @registered.delete(record)
  def __context_switch(own, target, word) = word
  def __context_switch_value(own, target, value) = value
end

class ContextOwnerTest < Minitest::Test
  def setup
    @owner = ContextOwnerMemory.new
  end
  def test_allocates_guards_and_releases_owned_mappings
    record = @owner.__context_create(123, 456, 1)
    assert_equal [[65536, 65536, 0], [196608, 65536, 0]], @owner.guards
    assert_equal 196608, @owner.memory[record + 96]
    assert_equal [record + 176], @owner.registered
    @owner.__context_release(record)
    assert_empty @owner.registered
    assert_equal [[65536, 196608], [record, 4096]], @owner.unmapped
  end
  def test_guard_failure_unmaps_before_raising
    [1, 2].each do |guard|
      owner = ContextOwnerMemory.new
      owner.fail_guard = guard
      assert_raises(RuntimeError) { owner.__context_create(123, 456, 4096) }
      assert_equal [[65536, 196608]], owner.unmapped
      assert_empty owner.registered
    end
  end
  def test_yield_requires_running_child_and_suspended_resumer
    record = @owner.__context_create(123, 456, 4096)
    assert_raises(RuntimeError) { @owner.__context_yield(record, 42) }
    @owner.memory[record + 200] = 2
    assert_raises(RuntimeError) { @owner.__context_yield(record, 42) }
    @owner.memory[456 + 200] = 3
    assert_equal 42, @owner.__context_yield(record, 42)
    @owner.memory[record + 240] = 0
    assert_raises(RuntimeError) { @owner.__context_yield(record, 42) }
  end

  def test_transfer_modes_cannot_be_mixed
    record = @owner.__context_create(123, 456, 4096)
    assert_raises(RuntimeError) { @owner.__context_resume_value(456, record, "value") }
    @owner.memory[record + 248] = 1
    assert_raises(RuntimeError) { @owner.__context_resume(456, record, 42) }
    assert_equal "value", @owner.__context_resume_value(456, record, "value")
  end

  def test_live_contexts_cannot_be_released_or_resumed_while_running
    record = @owner.__context_create(123, 456, 4096)
    [2, 3].each do |state|
      @owner.memory[record + 200] = state
      assert_raises(RuntimeError) { @owner.__context_release(record) }
    end
    @owner.memory[record + 200] = 2
    assert_raises(RuntimeError) { @owner.__context_resume(456, record, 1) }
    @owner.memory[record + 200] = 1
    assert_raises(RuntimeError) { @owner.__context_resume(456, record, 1) }
    assert_raises(RuntimeError) { @owner.__context_resume(record, record, 1) }
    assert_empty @owner.unmapped
    @owner.__context_release(record)
    assert_equal 2, @owner.unmapped.size
  end
end
