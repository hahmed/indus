array_fiber = Fiber.new { [1, 2] }
p array_fiber.resume
hash_fiber = Fiber.new { { "a" => [3, 4] } }
p hash_fiber.resume
[nil, true, false, 1.25, [5, 6], { "x" => 7 }].each do |value|
  fiber = Fiber.new { |input| GC.start; input }
  p fiber.resume(value)
end
