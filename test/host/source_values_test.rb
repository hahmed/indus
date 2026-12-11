require "minitest/autorun"
require_relative "../../lib/indus"

# Private VM-lifetime source constant capability; NOT Date effect execution.
class SourceValuesTest < Minitest::Test
  def bindings
    Indus::Native::Registry.new.tap do |registry|
      registry.managed_bind(:ascii, operation: :permanent_usascii_string)
      registry.managed_bind(:freeze_string, operation: :permanent_freeze_string)
      registry.managed_bind(:freeze_array, operation: :permanent_freeze_string_array)
    end
  end

  def test_canonical_values_queries_and_mutations_after_helper_exit_and_three_moves
    source = <<~RUBY
      def install
        value = __native_managed_call(:ascii, "A")
        raise "identity" unless __handle(__native_managed_call(:freeze_string, value)) == __handle(value)
        values = []
        values << nil
        values << value
        raise "array identity" unless __handle(__native_managed_call(:freeze_array, values)) == __handle(values)
        values
      end
      def source_byte_effect
        $source_argument_effects += 1
        66
      end
      $source_argument_effects = 0
      array = install
      previous = __handle(array)
      3.times do
        GC.start
        current = __handle(array)
        raise "did not move" if current == previous
        previous = current
        raise "array frozen state" unless array.frozen?
        raise "nil element" unless array[0].nil?
        value = array[1]
        raise "String frozen state" unless value.frozen?
        raise "encoding" unless value.encoding.name == "US-ASCII"
        raise "content" unless value == "A"
        begin
          array[1] = "B"
          raise "array mutated"
        rescue FrozenError
        end
        begin
          value.setbyte(0, source_byte_effect)
          raise "String mutated"
        rescue FrozenError
        end
      end
      raise "argument effects lost" unless $source_argument_effects == 3
      0
    RUBY
    unit = Indus.compile(source, native: bindings)
    assert_equal 0, Indus::Metal.run(unit)
    klass = unit.lower.classes.fetch(:IndusSourceValue)
    assert_includes klass.ivars, :@string
    assert_includes klass.ivars, :@array
    assert unit.asm.gc_globals.any? { |offset, _| offset == unit.globals[:$__indus_source_values] }
    assert unit.funcs.all? { |f| f.all.none? { |i| i.op == :native_call } }
  end

  def test_canonical_time_identity_without_fake_native_payload
    unit = Indus.compile(<<~RUBY)
      raise "Time superclass" unless Time.superclass.name == "Object"
      raise "Time Comparable" unless Time.ancestors.include?(Comparable)
      0
    RUBY
    assert_equal 0, Indus::Metal.run(unit)
    assert_equal :Object, unit.lower.classes.fetch(:Time).superclass.name
    error = assert_raises(Indus::RequireError) { Indus.compile('Time.new') }
    assert_includes error.message, "Time native payload allocation unsupported"
    override = Indus.compile('class Time; def self.new; 23; end; end; raise "override" unless Time.new == 23; 0')
    assert_equal 0, Indus::Metal.run(override)
  end

  def test_ordered_managed_constant_publication_and_namespace_identity
    registry = bindings
    registry.managed_const(:Sample, :WORDS, key: :words, type: [:arr, :str])
    source = <<~RUBY
      class Sample; end
      raise "early presence" if Sample.const_defined?(:WORDS)
      begin
        Sample::WORDS
        raise "early read escaped"
      rescue NameError
      end
      value = __native_managed_call(:ascii, "A")
      __native_managed_call(:freeze_string, value)
      values = [nil, value]
      __native_managed_call(:freeze_array, values)
      __native_const_register(:Sample, :WORDS, values)
      raise "late presence" unless Sample.const_defined?(:WORDS)
      raise "same slot" unless __handle(Sample::WORDS) == __handle(__native_permanent_value(:words))
      GC.start
      raise "constant Array" unless Sample::WORDS.frozen?
      raise "constant String" unless Sample.const_get(:WORDS)[1].encoding.name == "US-ASCII"
      begin
        __native_const_register(:Sample, :WORDS, values)
        raise "duplicate registration escaped"
      rescue RuntimeError
      end
      0
    RUBY
    unit = Indus.compile(source, native: registry)
    assert_equal 0, Indus::Metal.run(unit)
    assert unit.globals.key?(:"Sample::WORDS")
    assert unit.asm.gc_globals.any? { _1[0] == unit.globals.fetch(:"Sample::WORDS") }
  end

  def test_source_copies_refuse_instead_of_losing_encoding_or_frozen_state
    %w[dup clone].each do |method|
      source = "value = __native_managed_call(:ascii, 'A'); __native_managed_call(:freeze_string, value); value.#{method}.encoding.name"
      error = assert_raises(RuntimeError) { Indus.compile(source, native: bindings) }
      assert_includes error.message, "copying source-initializer"
    end
  end

  def test_private_state_and_wrong_array_domain_refuse
    error = assert_raises(RuntimeError) { Indus.compile('$__indus_source_values = []', native: bindings) }
    assert_includes error.message, "metadata is private"
    error = assert_raises(RuntimeError) { Indus.compile('__source_usascii_string("x")', native: bindings) }
    assert_includes error.message, "trusted core"
    error = assert_raises(RuntimeError) { Indus.compile('__native_managed_call(:freeze_array, [1])', native: bindings) }
    assert_includes error.message, "source value argument contract mismatch"
  end
end
