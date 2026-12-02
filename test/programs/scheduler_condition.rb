require_relative "../../lib/indus/stdlib/indus/scheduler"
scheduler = IndusScheduler.new
mutex = scheduler.mutex
condition = scheduler.condition_variable
p condition.signal.equal?(condition)
waiter = scheduler.add(Fiber.new do
  text = 123.to_s + "-waiting"
  mutex.synchronize do
    puts text
    p condition.wait(mutex).equal?(condition)
    p mutex.owned?
    puts text
  end
end)
scheduler.add(Fiber.new do
  mutex.synchronize do
    puts "signal"
    condition.signal
    Fiber.yield
    GC.start
    puts "release"
  end
end)
3.times { scheduler.step }
p waiter.state
scheduler.run
p mutex.locked?
