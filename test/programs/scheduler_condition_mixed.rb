require_relative "../../lib/indus/stdlib/indus/scheduler"
scheduler = IndusScheduler.new
condition = scheduler.condition_variable
mutex = scheduler.mutex
monitor = scheduler.monitor
scheduler.add(Fiber.new { mutex.synchronize { condition.wait(mutex); puts "mutex awake" } })
scheduler.add(Fiber.new { mutex.synchronize { condition.signal } })
scheduler.run
scheduler.add(Fiber.new { monitor.synchronize { condition.wait(monitor); puts "monitor awake" } })
scheduler.add(Fiber.new { monitor.synchronize { condition.signal } })
scheduler.run
p mutex.locked?
p monitor.mon_locked?
