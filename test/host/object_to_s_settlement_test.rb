require "minitest/autorun"
require_relative "../../lib/indus"

class ObjectToSSettlementTest < Minitest::Test
  def test_recursive_parser_interpolation_is_bound_before_codegen
    source = File.read(File.expand_path("../programs/parser_program.rb", __dir__))
    unit = Indus.compile(source)
    %i[main BinOp#to_s Assign#to_s].each do |name|
      function = unit.funcs.find { _1.name == name }
      assert function, name.to_s
      refute function.all.any? { _1.op == :mcall }, name.to_s
      dispatches = function.all.select { _1.op == :pcall }
      refute_empty dispatches, name.to_s
      dispatches.each do |dispatch|
        assert Indus::Types.classes_of(Indus::Types.of(function, dispatch.args[1])), name.to_s
      end
    end
  end

  def test_recursive_field_interpolation_keeps_natural_object_dispatch
    unit = Indus.compile(<<~RUBY)
      class Leaf
        def to_s; "leaf"; end
      end
      class Link
        def initialize(value); @value = value; end
        def to_s; "(\#{@value})"; end
      end
      def choose(flag)
        flag ? Leaf.new : Link.new(Leaf.new)
      end
      puts choose(true)
      puts choose(false)
      puts Link.new(choose(false))
    RUBY
    function = unit.funcs.find { _1.name == :"Link#to_s" }
    refute function.all.any? { _1.op == :mcall }
    dispatch = function.all.find { _1.op == :pcall }
    assert dispatch
    assert_equal :str, dispatch.ty
    assert_equal [:poly, [:Leaf, :Link]], Indus::Types.of(function, dispatch.args[1])
  end
end
