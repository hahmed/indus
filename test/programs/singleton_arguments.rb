a = Object.new
def a.value(x = ($default_receiver = self; 7))
  x
end
puts a.value
puts $default_receiver.equal?(a)
puts a.value(9)

def a.total(first, *rest)
  sum = first
  rest.each { |n| sum += n }
  sum
end
puts a.total(1, 2, 3)
puts a.total(4)
