require_relative "../../lib/indus/stdlib/indus/scheduler"
scheduler = IndusScheduler.new
scheduler.add(Fiber.new {})
scheduler.run
mutex = scheduler.mutex
condition = scheduler.condition_variable
begin
  condition.wait(mutex)
rescue ThreadError => error
  puts error.message
end
mutex.lock
begin
  condition.wait(mutex, 0)
rescue NotImplementedError => error
  puts error.message
end
p mutex.owned?
begin
  condition.wait(mutex)
rescue ThreadError => error
  puts error.message
end
p mutex.owned?
begin
  IndusScheduler.new.condition_variable.wait(mutex)
rescue ThreadError => error
  puts error.message
end
p mutex.owned?
mutex.unlock
p scheduler.run
