fiber = Fiber.new do |a, b|
  x, y = Fiber.yield(a + b, a * b)
  x - y
end
puts fiber.resume(3, 4).inspect
puts fiber.resume(10, 2)
begin
  fiber.resume
rescue FiberError => error
  puts error.class
end
