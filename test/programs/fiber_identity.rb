root = Fiber.current
puts root.equal?(Fiber.current)
child = Fiber.new do
  puts root.equal?(Fiber.current)
  Fiber.yield 7
  puts root.equal?(Fiber.current)
  9
end
puts child.alive?
puts child.resume
puts root.equal?(Fiber.current)
puts child.resume
puts child.alive?
