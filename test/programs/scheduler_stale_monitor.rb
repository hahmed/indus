require_relative "../../lib/indus/stdlib/indus/scheduler"
scheduler = IndusScheduler.new
monitor = scheduler.monitor
monitor.enter
scheduler.add(Fiber.new { monitor.synchronize {} })
scheduler.add(Fiber.new { monitor.synchronize {} })
first = scheduler.add(Fiber.new { monitor.synchronize {}; scheduler.park })
second = scheduler.add(Fiber.new { monitor.synchronize {} })
4.times { scheduler.step }
scheduler.wake(first)
monitor.exit
2.times { scheduler.step }
p first.state
p second.state
scheduler.wake(first)
scheduler.run
p monitor.mon_locked?
