fiber = Fiber.new do
  saved = ["held-" + "value", [17, 23]]
  Fiber.yield "suspended"
  puts saved[0]
  puts saved[1].sum
end
puts fiber.resume
i = 0
while i < 30000
  garbage = "allocation-" + i.to_s + ("x" * 128)
  i += 1
end
fiber.resume
