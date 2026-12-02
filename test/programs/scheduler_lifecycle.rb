require_relative "../../lib/indus/stdlib/indus/scheduler"
scheduler = IndusScheduler.new
fiber = Fiber.new { scheduler.park; puts "awake" }
task = scheduler.add(fiber)
begin
  scheduler.add(fiber)
rescue ThreadError => error
  puts error.message
end
begin
  scheduler.run
rescue ThreadError => error
  puts error.message
end
p task.state
begin
  IndusScheduler.new.wake(task)
rescue ThreadError => error
  puts error.message
end
p scheduler.wake(task)
scheduler.run
p task.state
p scheduler.wake(task)
begin
  scheduler.park
rescue ThreadError => error
  puts error.message
end
root = Fiber.current
failed = scheduler.add(Fiber.new { raise ArgumentError, "task failed" })
begin
  scheduler.run
rescue ArgumentError => error
  puts error.message
end
p failed.state
p failed.error.class
p root.equal?(Fiber.current)
