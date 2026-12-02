require_relative "../../lib/indus/stdlib/indus/scheduler"
scheduler = IndusScheduler.new
scheduler.add(Fiber.new do
  text = 123.to_s + "-first"
  3.times do
    puts text
    Fiber.yield
  end
end)
scheduler.add(Fiber.new do
  text = 456.to_s + "-second"
  3.times do
    GC.start
    puts text
    Fiber.yield
  end
end)
scheduler.run
p scheduler.step
