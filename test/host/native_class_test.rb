require "minitest/autorun"
require_relative "../../lib/indus"

class NativeClassTest < Minitest::Test
  SOURCE = <<~RUBY
    class NativeFixture
      def __native_allocate_fixture
        __native_word_set(:stage, 42)
      end
      def initialize
        raise "allocation was skipped" unless __native_word_get(:stage) == 42
        @seen = 44
      end
      def check = __native_word_get(:stage) + @seen
    end
  RUBY

  def registry(allocator: :__native_allocate_fixture)
    Indus::Native::Registry.new.tap do |bindings|
      bindings.imported_class(:NativeFixture, allocator: allocator)
      bindings.words(:NativeFixture, :stage)
    end
  end

  def test_allocation_stage_precedes_initialize
    unit = Indus.compile(SOURCE + 'raise "bad state" unless NativeFixture.new.check == 86; 0', native: registry)
    assert_equal 0, Indus::Metal.run(unit)
  end

  def test_opaque_allocation_cannot_be_enabled_by_a_ruby_initialize
    error = assert_raises(Indus::Native::Error) do
      Indus.compile(SOURCE + 'NativeFixture.new', native: registry(allocator: nil))
    end
    assert_includes error.message, "native allocation unavailable"
  end

  def test_run_owned_allocation_refuses_loops_multiple_sites_helpers_and_subclasses
    [
      'i=0; while i<2; NativeFixture.new; i+=1; end',
      'NativeFixture.new; NativeFixture.new',
      'def make_fixture; NativeFixture.new; end; make_fixture',
      'class ChildFixture < NativeFixture; end; ChildFixture.new',
    ].each do |program|
      assert_raises(Indus::Native::Error, program) { Indus.compile(SOURCE + program, native: registry) }
    end
  end

  def test_allocator_alias_replacement_is_not_a_native_allocation_stage
    replacement = <<~RUBY
      class NativeFixture
        def replacement; 0; end
        alias __native_allocate_fixture replacement
      end
      NativeFixture.new
    RUBY
    error = assert_raises(Indus::Native::Error) { Indus.compile(SOURCE + replacement, native: registry) }
    assert_includes error.message, "allocation method replaced"
  end

  def test_native_refusals_are_bottom_typed_and_reachability_checked
    program = <<~RUBY
      def missing_operation
        __native_unavailable("fixture#missing_operation")
      end
      0
    RUBY
    assert_equal 0, Indus::Metal.run(Indus.compile(program, native: Indus::Native::Registry.new))
    error = assert_raises(Indus::RequireError) do
      Indus.compile(program + 'missing_operation', native: Indus::Native::Registry.new)
    end
    assert_includes error.message, "fixture#missing_operation"
  end
end
