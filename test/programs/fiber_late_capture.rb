fiber = nil
counter = 0
fiber = Fiber.new do
  GC.start
  p fiber.equal?(Fiber.current)
  counter += 1
  puts counter
end
counter = 41
fiber.resume
p counter
