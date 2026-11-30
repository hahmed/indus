class LatePrintedExpectation
  def initialize(value)
    @value = value
  end
  def matches(other)
    puts @value == other
    puts @value.inspect
  end
end
class Object
  def expectation
    LatePrintedExpectation.new(self)
  end
end
module LatePrintedSource
  module_function
  def number
    100
  end
end
source = LatePrintedSource
source.number.expectation.matches(100)
