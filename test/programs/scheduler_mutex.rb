require_relative "../../lib/indus/stdlib/indus/scheduler"
scheduler = IndusScheduler.new
mutex = scheduler.mutex
scheduler.add(Fiber.new do
  mutex.lock
  puts "owner"
  Fiber.yield
  GC.start
  puts "release"
  mutex.unlock
end)
scheduler.add(Fiber.new do
  puts "waiter one"
  mutex.synchronize do
    puts "acquired one"
    p mutex.owned?
    Fiber.yield
  end
end)
scheduler.add(Fiber.new do
  puts "waiter two"
  mutex.synchronize { puts "acquired two" }
end)
scheduler.run
p mutex.locked?
