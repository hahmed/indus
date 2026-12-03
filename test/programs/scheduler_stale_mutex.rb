require_relative "../../lib/indus/stdlib/indus/scheduler"
scheduler = IndusScheduler.new
mutex = scheduler.mutex
mutex.lock
scheduler.add(Fiber.new { mutex.synchronize {} })
scheduler.add(Fiber.new { mutex.synchronize {} })
first = scheduler.add(Fiber.new { mutex.synchronize {}; scheduler.park })
second = scheduler.add(Fiber.new { mutex.synchronize {} })
4.times { scheduler.step }
scheduler.wake(first)
mutex.unlock
2.times { scheduler.step }
p first.state
p second.state
scheduler.wake(first)
scheduler.run
p mutex.locked?
