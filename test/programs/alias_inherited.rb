class Base
  attr_reader :label

  def initialize(label)
    @label = label
  end

  def greet
    "hello:" + @label
  end
end

class Sub < Base
  alias_method :salute, :greet
  alias tag label
end

s = Sub.new("world")
puts s.salute
puts s.tag
