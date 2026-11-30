class PrintedValue
  def initialize(value)
    @value = value
  end
  def show
    p @value
  end
end

def print_argument(value)
  p value
end

def returned(values, index)
  values[index]
end

values = [1, 2.5, nil, "text"]
values.each { |value| print_argument(value) }
puts returned(values, 0)
p returned(values, 1)
PrintedValue.new(3.5).show
PrintedValue.new("field").show
PrintedValue.new(nil).show

index = 0
value = 1.5
while index < 2
  p value
  value = "joined"
  index += 1
end
