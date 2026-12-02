require_relative "../../lib/indus/stdlib/indus/scheduler"
scheduler = IndusScheduler.new
first = scheduler.add(Fiber.new do
  text = 123.to_s + "-first"
  puts text
  scheduler.park
  puts text
end)
scheduler.add(Fiber.new do
  GC.start
  puts "second"
  p scheduler.wake(first)
  p scheduler.wake(first)
end)
scheduler.run
p first.state
p scheduler.step
