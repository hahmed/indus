Thread.current[:request] = "root"
child = Fiber.new do
  puts Thread.current[:request].nil?
  Thread.current[:request] = "child"
  Fiber.yield Thread.current[:request]
  puts Thread.current[:request]
end
puts child.resume
puts Thread.current[:request]
child.resume
puts Thread.current[:request]
