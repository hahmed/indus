require_relative "../../lib/indus/stdlib/indus/scheduler"
scheduler = IndusScheduler.new
mutex = scheduler.mutex
condition = scheduler.condition_variable
first = scheduler.add(Fiber.new { mutex.synchronize { condition.wait(mutex) }; scheduler.park })
second = scheduler.add(Fiber.new { mutex.synchronize { condition.wait(mutex) } })
2.times { scheduler.step }
scheduler.wake(first)
scheduler.step
GC.start
condition.broadcast
p first.state
p second.state
scheduler.wake(first)
scheduler.run
p first.state
p second.state
