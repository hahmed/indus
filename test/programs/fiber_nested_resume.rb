root = Fiber.current
outer = Fiber.new do
  owner = Fiber.current
  inner = Fiber.new do
    puts Fiber.current.equal?(owner)
    Fiber.yield "inner pause"
    "inner done"
  end
  puts inner.resume
  puts Fiber.current.equal?(owner)
  Fiber.yield "outer pause"
  puts inner.resume
  puts Fiber.current.equal?(owner)
  "outer done"
end
puts outer.resume
puts Fiber.current.equal?(root)
puts outer.resume
puts Fiber.current.equal?(root)
