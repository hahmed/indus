require "minitest/autorun"
require "open3"
require "rbconfig"
require_relative "../../lib/indus"

class SettlementConformanceTest < Minitest::Test
  def test_provisional_integer_index_widening_matches_cruby_adversarial_shifts
    source = <<~RUBY
      class Holder
        def initialize(value)
          @value = value
        end

        def set(value)
          @value = value
        end

        def at(index)
          @value[index]
        end
      end

      def pick(value, index)
        value[index]
      end

      indices = [-1, 0, 1, 62, 63, 64, 65, 1000]
      [5, 4, 0, -1, -2, -5].each do |n|
        indices.each do |idx|
          puts pick(n, idx)
        end
      end
      puts pick([42, 43], 0)
      puts pick("hi", 1)

      holder = Holder.new(-5)
      indices.each { |idx| puts holder.at(idx) }
      holder.set([99])
      puts holder.at(0)
      holder.set("ok")
      puts holder.at(0)
    RUBY
    assert_matches_cruby(source)
  end

  def test_provisional_symbol_index_widening_and_out_of_range_nil_matches_cruby
    source = <<~RUBY
      class Box
        def initialize(value)
          @value = value
        end

        def set(value)
          @value = value
        end

        def at(index)
          @value[index]
        end
      end

      def pick(value, index)
        value[index]
      end

      [-4, -3, -1, 0, 2, 3, 99].each do |idx|
        item = pick(:abc, idx)
        puts item.nil?
        p item
      end
      puts pick([42], 0)
      puts pick("xyz", 1)

      box = Box.new(:sym)
      puts box.at(-1)
      puts box.at(99).nil?
      puts box.at(-10).nil?
      box.set([7])
      puts box.at(0)
    RUBY
    assert_matches_cruby(source)
  end

  def test_heterogeneous_dynamic_frozen_refuses_without_inventing_freeze_state
    source = <<~RUBY
      class Ordinary; end

      class CustomFrozen
        def frozen?
          true
        end
      end

      items = [
        "frozen".freeze,
        "mutable",
        [1, 2].freeze,
        Ordinary.new,
        CustomFrozen.new,
        nil,
        true,
        false,
        1.5,
        :sym,
        1,
      ]
      items.each { |item| puts item.frozen? }
    RUBY
    error_plain = assert_raises(RuntimeError) { Indus.compile(source) }
    assert_includes error_plain.message, "frozen? on dynamic receiver unsupported"

    error_source = assert_raises(RuntimeError) { Indus.compile(source, native: source_value_registry) }
    assert_includes error_source.message, "frozen? through unsupported source-value representation: :dyn"
  end

  def test_provisional_ivar_frozen_widening_refuses_in_both_modes
    source = <<~RUBY
      class Box
        def initialize(value)
          @value = value
        end

        def set(value)
          @value = value
        end

        def state
          @value.frozen?
        end
      end

      box = Box.new(1)
      puts box.state
      box.set("hi".freeze)
      puts box.state
    RUBY
    error_plain = assert_raises(RuntimeError) { Indus.compile(source) }
    assert_includes error_plain.message, "frozen? on dynamic receiver unsupported"

    error_source = assert_raises(RuntimeError) { Indus.compile(source, native: source_value_registry) }
    assert_includes error_source.message, "frozen? through unsupported source-value representation: :dyn"
  end

  def test_settled_non_dynamic_frozen_matches_cruby
    source = <<~RUBY
      class CustomFrozen
        def frozen?
          true
        end
      end

      class Ordinary; end

      puts 1.frozen?
      puts 1.5.frozen?
      puts :sym.frozen?
      puts true.frozen?
      puts false.frozen?
      puts nil.frozen?
      puts "hi".frozen?
      puts Ordinary.new.frozen?
      puts CustomFrozen.new.frozen?
    RUBY
    assert_matches_cruby(source)
  end

  def test_provisional_integer_bit_index_waits_for_index_operand_and_records_assumed
    state = %i[@settled @settled_epoch @discovery_epoch].to_h do |name|
      [name, Indus::Types.instance_variable_get(name)]
    end
    function = Indus::Func.new(:pending_bit_index, 1)
    function.ptypes = [:int]
    block = function.new_block(:entry)
    receiver = Indus::Inst.new(:const, [5]).tap { _1.ty = :int; _1.block = block }
    index = Indus::Inst.new(:idx, [receiver, function.params[0]]).tap { _1.block = block }
    block << receiver
    block << index

    Indus::Types.instance_variable_set(:@settled, true)
    Indus::Types.instance_variable_set(:@discovery_epoch, 2)
    Indus::Types.instance_variable_set(:@settled_epoch, 1) # stale epoch: receiver is const (stable), index param is provisional
    Indus::Types.index(function, index)
    assert_equal :idx, index.op
    assert_nil index.assumed

    Indus::Types.instance_variable_set(:@settled_epoch, 2) # settled epoch: index param is now ready
    Indus::Types.index(function, index)
    assert_equal :and, index.op
    assert_equal [receiver, [:exact, :int]], index.assumed
    shift = block.insts.find { _1.op == :shr }
    assert shift
    assert_equal [function.params[0], [:exact, :int]], shift.assumed
  ensure
    state&.each { |name, value| Indus::Types.instance_variable_set(name, value) }
  end

  def test_late_widening_index_operand_on_constant_integer_refuses_instead_of_shifting_tag
    source = <<~RUBY
      class IndexHolder
        def initialize(index)
          @index = index
        end

        def set(index)
          @index = index
        end

        def bit
          5[@index]
        end
      end

      holder = IndexHolder.new(0)
      puts holder.bit
      holder.set("bad")
      puts holder.bit
    RUBY
    error = assert_raises(RuntimeError) { Indus.compile(source) }
    assert_includes error.message, "[] on :int"
  end

  def test_private_source_and_native_helpers_refuse_indirect_invocation
    [
      'self.__source_usascii_string("x")',
      'send(:__source_usascii_string, "x")',
      'send(:__native_fatal_unavailable, "boom")',
      'puts $__indus_source_values.nil?',
      'class IndusSourceValue; def leak; @frozen_value; end; end; 0',
      'IndusSourceValue.new("a", nil, 1)',
    ].each do |source|
      error = assert_raises(StandardError, source) do
        unit = Indus.compile(source, native: source_value_registry)
        run_stdout(unit)
      end
      refute_empty error.message, source
    end
  end

  private
    def source_value_registry
      Indus::Native::Registry.new.tap do |registry|
        registry.managed_bind(:ascii, operation: :permanent_usascii_string)
        registry.managed_bind(:freeze_string, operation: :permanent_freeze_string)
        registry.managed_bind(:freeze_array, operation: :permanent_freeze_string_array)
      end
    end

    def assert_matches_cruby(source)
      want, err, status = Open3.capture3(RbConfig.ruby, "-e", source)
      assert status.success?, err
      unit = Indus.compile(source)
      assert_equal want, run_stdout(unit)
    end

    def run_stdout(unit)
      reader, writer = IO.pipe
      pid = fork do
        reader.close
        $stdout.reopen(writer)
        writer.close
        Indus::Metal.run(unit)
      end
      writer.close
      output = reader.read
      reader.close
      _, status = Process.wait2(pid)
      assert status.success?, "compiled program failed (status=#{status.inspect})"
      output
    end
end
