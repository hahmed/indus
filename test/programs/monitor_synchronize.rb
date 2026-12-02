require "monitor"
monitor = Monitor.new
p monitor.synchronize { 42 }
p monitor.synchronize { puts "nil result" }
p monitor.mon_locked?
p monitor.synchronize { monitor.synchronize { "nested" } }
p monitor.mon_locked?
monitor.enter
fiber = Fiber.new do
  GC.start
  p monitor.mon_owned?
  p monitor.try_enter
  Fiber.yield
  p monitor.try_enter
  p monitor.mon_owned?
  monitor.exit
end
fiber.resume
p monitor.mon_owned?
monitor.exit
GC.start
fiber.resume
p monitor.mon_locked?

abandoned = Monitor.new
Fiber.new { abandoned.enter }.resume
GC.start
3.times { Fiber.new { p abandoned.try_enter }.resume }
p abandoned.mon_locked?
