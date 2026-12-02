require_relative "../../lib/indus/stdlib/indus/scheduler"
scheduler = IndusScheduler.new
monitor = scheduler.monitor
condition = scheduler.condition_variable
scheduler.add(Fiber.new do
  monitor.enter
  monitor.enter
  puts "recursive wait"
  condition.wait(monitor)
  p monitor.mon_owned?
  monitor.exit
  p monitor.mon_owned?
  monitor.exit
  p monitor.mon_locked?
end)
scheduler.add(Fiber.new do
  monitor.synchronize do
    puts "signaler acquired"
    condition.signal
    Fiber.yield
    GC.start
    puts "signaler release"
  end
end)
scheduler.run
p monitor.mon_locked?
