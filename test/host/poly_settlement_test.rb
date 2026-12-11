require "minitest/autorun"
require_relative "../../lib/indus"

class PolySettlementTest < Minitest::Test
  def test_late_helper_inspection_uses_tagged_dispatch
    assert_tagged_inspection("late_helper_print_settlement.rb", :"LatePrintedExpectation#matches")
  end

  def test_late_nullable_family_inspection_uses_tagged_dispatch
    assert_tagged_inspection("late_nil_family_field_types.rb", :"ValueCheck#check")
  end

  def test_settled_object_set_still_dispatches
    unit = Indus.compile(<<~RUBY)
      class First
        def render; "first"; end
      end
      class Second
        def render; "second"; end
      end
      def show(value)
        puts value.render
      end
      show(First.new)
      show(Second.new)
    RUBY
    function = unit.funcs.find { _1.name == :show }
    dispatch = function.all.find { _1.op == :pcall }
    assert dispatch
    assert_equal [:poly, [:First, :Second]], Indus::Types.of(function, dispatch.args[1])
    assert_equal :str, dispatch.ty
  end

  def test_untyped_result_does_not_waive_receiver_validation
    unit = Indus.compile("puts 0")
    function = Indus::Func.new(:invalid_dispatch, 1)
    function.ptypes = [:dyn]
    dispatch = Indus::Inst.new(:pcall, [[], function.params.first])
    function.entry << dispatch
    assert_nil dispatch.ty
    error = assert_raises(RuntimeError) { Indus::Types.validate_native([function], unit.lower.classes) }
    assert_includes error.message, "naturally object-typed receiver"
  end

  private
    def assert_tagged_inspection(filename, method)
      source = File.read(File.expand_path("../programs/#{filename}", __dir__))
      unit = Indus.compile(source)
      function = unit.funcs.find { _1.name == method }
      assert function
      refute function.all.any? { _1.op == :pcall && Indus::Types.of(function, _1.args[1]) == :dyn }
      inspector = function.all.find { _1.op == :call && _1.args.first.name == :__dyn_inspect }
      assert inspector
      assert_equal :str, inspector.ty
      assert function.all.any? { _1.op == :dyn_tag }
      assert function.all.any? { _1.op == :puts_str }
    end
end
