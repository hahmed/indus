require "minitest/autorun"
require_relative "../../lib/indus"

class FiberBoundaryTest < Minitest::Test
  def test_unsupported_shapes_refuse_explicitly
    {
      'Fiber.new' => 'requires a block',
      'Fiber.new { |a, b| a }' => 'zero or one plain parameter',
      'Fiber.new { |a = 3| a }' => 'zero or one plain parameter',
      'Fiber.new { |*args| args }' => 'zero or one plain parameter',
      'Fiber.new { |; local| local }' => 'parameter form is not supported',
      'def make; Fiber.new { return 1 }; end; make' => 'nonlocal return/break',
      'Thread.new { Fiber.current.alive? }.value' => 'real thread-local execution contexts'
    }.each do |source, message|
      error = assert_raises(RuntimeError) { Indus.compile(source) }
      assert_includes error.message, message
    end
  end
end
