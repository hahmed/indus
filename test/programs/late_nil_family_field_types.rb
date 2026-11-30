class ValueCheck
  def initialize(value)
    @value = value
  end

  def check(expected)
    puts(@value == expected)
    puts @value.inspect
  end
end

class Object
  def checked_value
    ValueCheck.new(self)
  end
end

{0 => [0, 0], 2 => [2, -2]}.each do |expected, values|
  values.each do |value|
    value.abs.checked_value.check(expected)
  end
end
