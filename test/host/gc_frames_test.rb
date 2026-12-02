require "minitest/autorun"

# Exercise the runtime Ruby directly against synthetic memory and typed maps.
class FrameScannerMemory
  class_eval File.read(File.expand_path("../../lib/indus/rt/gc.rb", __dir__))
  attr_reader :memory, :forwarded

  def initialize
    @memory = Hash.new(0)
    @forwarded = []
  end

  def __gbase = 5000
  def __ld(address) = @memory[address]
  def __ld32(address) = @memory[address]
  def __st(address, value) = @memory[address] = value

  def __gc_forward(slot, tid, from, from_end, free, wtop, bitmap, types)
    @forwarded << [slot, tid, types]
    @memory[slot] += 100 # simulate relocation, not just root enumeration
    @memory[5072] = free + 16
    @memory[5080] = wtop + 16
  end

  def table(address, start_pc, end_pc)
    [1, 0, 1, start_pc, end_pc, 1, 24, 7].each_with_index do |word, index|
      @memory[address + index * 4] = word
    end
  end

  def chain(child, parent, return_pc)
    @memory[child] = parent
    @memory[child + 8] = return_pc
    @memory[parent] = 0
    @memory[parent + 24] = 900
  end

  def scan(fp, free = 8000, wtop = 9000)
    __gc_frames(fp, 100, 200, free, wtop, 4000, 1000, 10000)
  end
end

class GCFramesTest < Minitest::Test
  def setup
    @scanner = FrameScannerMemory.new
    @scanner.table(1000, 0, 100)
  end

  def test_static_frame_roots_are_relocated
    @scanner.chain(2000, 3000, 10050)
    @scanner.scan(2000)
    assert_equal [[3024, 7, 1004]], @scanner.forwarded
    assert_equal 1000, @scanner.memory[3024]
    assert_equal 8016, @scanner.memory[5072]
    assert_equal 9016, @scanner.memory[5080]
  end

  def test_two_saved_chains_share_the_copy_cursor
    @scanner.chain(2000, 3000, 10050)
    @scanner.chain(2100, 3100, 10075)
    @scanner.scan(2000)
    @scanner.scan(2100, @scanner.memory[5072], @scanner.memory[5080])
    assert_equal [3024, 3124], @scanner.forwarded.map(&:first)
    assert_equal 8032, @scanner.memory[5072]
    assert_equal 9032, @scanner.memory[5080]
  end

  def test_runtime_compiled_frame_uses_its_own_type_table
    @scanner.table(6000, 20, 40)
    @scanner.memory[5096] = 7000
    @scanner.memory[7008] = 12000
    @scanner.memory[7016] = 6000
    @scanner.chain(2000, 3000, 12030)
    @scanner.scan(2000)
    assert_equal [[3024, 7, 6004]], @scanner.forwarded
  end

  def test_unknown_frame_stops_and_preserves_cursors
    @scanner.chain(2000, 3000, 99999)
    @scanner.scan(2000)
    assert_empty @scanner.forwarded
    assert_equal 8000, @scanner.memory[5072]
    assert_equal 9000, @scanner.memory[5080]
  end
end
