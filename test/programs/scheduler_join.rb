require_relative "../../lib/indus/stdlib/indus/scheduler"
scheduler = IndusScheduler.new
target = scheduler.add(Fiber.new { Fiber.yield; GC.start; 123.to_s + "-result" })
12.times do
  scheduler.add(Fiber.new { puts scheduler.value(target) })
end
13.times { scheduler.step }
scheduler.run
p scheduler.join(target).equal?(target)
puts scheduler.value(target)
p target.state
