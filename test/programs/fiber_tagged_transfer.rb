fiber = Fiber.new do |input|
  GC.start
  puts input
  received = Fiber.yield(["yielded", 7])
  GC.start
  puts received
  "result-" + received.to_s
end
p fiber.resume(123.to_s + "-input")
GC.start
puts fiber.resume(99)
