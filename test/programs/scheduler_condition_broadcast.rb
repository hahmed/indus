require_relative "../../lib/indus/stdlib/indus/scheduler"
scheduler = IndusScheduler.new
mutex = scheduler.mutex
condition = scheduler.condition_variable
scheduler.add(Fiber.new do
  mutex.synchronize do
    puts "first waiting"
    condition.wait(mutex)
    p mutex.owned?
    puts "first awake"
  end
end)
scheduler.add(Fiber.new do
  mutex.synchronize do
    puts "second waiting"
    condition.wait(mutex)
    p mutex.owned?
    puts "second awake"
  end
end)
scheduler.add(Fiber.new do
  mutex.synchronize do
    GC.start
    puts "broadcast"
    p condition.broadcast.equal?(condition)
  end
end)
scheduler.run
p condition.broadcast.equal?(condition)
p mutex.locked?
