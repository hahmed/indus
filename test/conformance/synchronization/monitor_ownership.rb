require "monitor"

monitor = Monitor.new
p monitor.mon_locked?
p monitor.mon_owned?
p monitor.try_enter
p monitor.try_enter
monitor.exit
p monitor.mon_owned?

fiber = Fiber.new do
  p monitor.mon_owned?
  p monitor.try_enter
  begin
    monitor.exit
  rescue ThreadError
    puts "wrong owner refused"
  end
end
fiber.resume
p monitor.mon_owned?
monitor.exit
p monitor.mon_locked?

begin
  monitor.synchronize { raise "release" }
rescue RuntimeError => error
  puts error.message
end
p monitor.mon_locked?
