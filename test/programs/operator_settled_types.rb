class SettledOperator
  def initialize(value)
    @value = value
  end
  def +(other)
    @value + other
  end
  def ==(other)
    @value == other
  end
end

def add_argument(value)
  value + 2
end

def same_argument(value)
  value == 3
end

def returned_object(values)
  values[0]
end

def returned_string(values)
  values[0]
end

puts add_argument(SettledOperator.new(3))
puts same_argument(SettledOperator.new(3))
puts same_argument(SettledOperator.new(4))
puts returned_object([SettledOperator.new(5)]) + 2
strings = ["ab", "cd"]
puts strings[0] * 2
puts returned_string(strings) * 3
index = 0
text = "a"
while index < 2
  puts text * 2
  text = "bc"
  index += 1
end
