fiber = Fiber.new do
  begin
    Fiber.yield "ready"
    raise ArgumentError, "inside fiber"
  ensure
    puts "child ensure"
  end
end
puts fiber.resume
begin
  fiber.resume
rescue ArgumentError => error
  puts error.message
end
puts fiber.alive?
begin
  Fiber.yield
rescue FiberError => error
  puts error.class
end
