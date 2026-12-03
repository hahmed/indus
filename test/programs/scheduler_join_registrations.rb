require_relative "../../lib/indus/stdlib/indus/scheduler"
scheduler = IndusScheduler.new
target = scheduler.add(Fiber.new { scheduler.park; GC.start; 123.to_s + "-result" })
first = scheduler.add(Fiber.new { puts "first:" + scheduler.value(target) })
11.times do
  scheduler.add(Fiber.new { puts "other:" + scheduler.value(target) })
end
13.times { scheduler.step }
scheduler.wake(first)
scheduler.step
GC.start
scheduler.wake(target)
scheduler.run
p first.state
p scheduler.join(target).equal?(target)
