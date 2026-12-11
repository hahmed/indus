require "minitest/autorun"
require_relative "../../lib/indus"

class ManagedValueTest < Minitest::Test
  def registry(type: :Rational)
    Indus::Native::Registry.new.tap do |bindings|
      bindings.managed_bind(:new_rational, operation: :rational_new2)
      bindings.permanent_root(:half, type: type)
    end
  end

  def test_canonical_private_factory_and_snapshot_root_survive_helper_exit_and_gc
    source = <<~RUBY
      def install
        value = __native_managed_call(:new_rational, 1, 2)
        __native_permanent_register(:half, value)
        before = __handle(value)
        value = nil
        before
      end
      before = install
      GC.start
      first = __handle(__native_permanent_value(:half))
      raise "first root did not move" if before == first
      GC.start
      second = __handle(__native_permanent_value(:half))
      raise "second root did not move" if first == second
      value = __native_permanent_value(:half)
      raise "canonical class" unless value.class.name == "Rational"
      raise "Numeric" unless value.is_a?(Numeric)
      raise "Comparable" unless value.is_a?(Comparable)
      raise "num" unless value.numerator == 1
      raise "den" unless value.denominator == 2
      raise "frozen" unless value.frozen?
      0
    RUBY
    unit = Indus.compile(source, native: registry)
    rational = unit.lower.classes.fetch(:Rational)
    assert_equal :Numeric, rational.superclass.name
    assert_equal [:Comparable], rational.superclass.mixins
    assert_equal 16, rational.ivars.size * 8 # two scalar fields; existing polymorphic hierarchy tagging may add its tag word
    assert_empty rational.ruby_ivars
    assert unit.funcs.any? { _1.all.any? { |i| i.op == :onew && i.args[0].equal?(rational) } }
    assert unit.funcs.all? { _1.all.none? { |i| i.op == :native_call } }
    offset = unit.globals.fetch(:__native_permanent_half)
    tid = unit.asm.gc_globals.find { _1[0] == offset }&.last
    assert_equal [3, rational.size, 0], unit.asm.gc_table.types.fetch(tid)
    assert_equal 0, Indus::Metal.run(unit)
  end

  def test_integer_snapshot_root_preserves_zero_and_scalar_product
    bindings = registry(type: :int)
    unit = Indus.compile(<<~RUBY, native: bindings)
      def install
        product = 86400 * 1000000000
        __native_permanent_register(:half, product)
        product = 0
        0
      end
      install
      GC.start
      raise "Integer product snapshot" unless __native_permanent_value(:half) == 86400000000000
      0
    RUBY
    assert_equal 0, Indus::Metal.run(unit)
    zero = Indus.compile('__native_permanent_register(:half, 0); GC.start; __native_permanent_value(:half)', native: registry(type: :int))
    assert_equal 0, Indus::Metal.run(zero)
  end

  def test_normalization_small_integer_domain_and_private_allocation
    source = <<~RUBY
      a = __rational_new2(2, 4)
      b = __rational_new2(-2, -4)
      c = __rational_new2(2, -4)
      z = __rational_new2(0, -5)
      raise "normalize" unless a.numerator == 1 && a.denominator == 2
      raise "sign" unless b.numerator == 1 && b.denominator == 2 && c.numerator == -1 && c.denominator == 2
      raise "zero" unless z.numerator == 0 && z.denominator == 1
      raise "text" unless a.to_s == "1/2" && a.inspect == "(1/2)"
      raise "private new" if Rational.respond_to?(:new)
      begin
        Rational.new(1, 2)
        raise "public constructor escaped"
      rescue NoMethodError
      end
      begin
        Rational.allocate
        raise "public allocation escaped"
      rescue NoMethodError
      end
      begin
        __rational_new2(1, 0)
        raise "zero denominator escaped"
      rescue ZeroDivisionError
      end
      begin
        __rational_new2(-(1 << 62), 1)
        raise "overflow domain escaped"
      rescue RangeError
      end
      0
    RUBY
    assert_equal 0, Indus::Metal.run(Indus.compile(source))
  end

  def test_fictional_ruby_ivar_access_and_mutation_refuse
    %w[instance_variables instance_variable_get(:@num) instance_variable_set(:@num,99)].each do |call|
      error = assert_raises(Indus::RequireError) { Indus.compile("value = __rational_new2(1,2); value.#{call}") }
      assert_match(/canonical value|immutable canonical/, error.message)
    end
  end

  def test_wrong_root_type_and_forged_private_allocation_refuse
    error = assert_raises(RuntimeError) { Indus.compile('__native_permanent_register(:half, "not a Rational")', native: registry) }
    assert_includes error.message, "permanent root value type mismatch"
    error = assert_raises(RuntimeError) { Indus.compile('__rational_alloc(1, 2)') }
    assert_includes error.message, "core private factory"
  end
end
