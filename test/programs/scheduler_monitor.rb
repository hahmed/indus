require_relative "../../lib/indus/stdlib/indus/scheduler"
scheduler = IndusScheduler.new
monitor = scheduler.monitor
scheduler.add(Fiber.new do
  monitor.enter
  monitor.mon_enter
  puts "recursive owner"
  Fiber.yield
  monitor.exit
  puts "still owned"
  p monitor.mon_owned?
  Fiber.yield
  GC.start
  monitor.mon_exit
  puts "released"
end)
scheduler.add(Fiber.new do
  puts "waiting"
  monitor.mon_synchronize do
    puts "acquired"
    p monitor.mon_owned?
    raise "release on error"
  end
end)
begin
  scheduler.run
rescue RuntimeError => error
  puts error.message
end
p monitor.mon_locked?
