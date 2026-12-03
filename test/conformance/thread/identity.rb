main = Thread.current
first = nil
first = Thread.new(21) do |number|
  p Thread.current.equal?(first)
  p Thread.current.equal?(main)
  number * 2
end
p first.join.equal?(first)
p first.value
p first.value
p Thread.current.equal?(main)
