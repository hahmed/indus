require_relative "../../lib/indus/stdlib/indus/scheduler"
scheduler = IndusScheduler.new
failed = scheduler.add(Fiber.new { raise ArgumentError, "join failure" })
begin
  scheduler.join(failed)
rescue ArgumentError => error
  puts error.message
end
begin
  scheduler.value(failed)
rescue ArgumentError => error
  puts error.message
end
blocked = scheduler.add(Fiber.new { scheduler.park })
begin
  scheduler.join(blocked)
rescue ThreadError => error
  puts error.message
end
p blocked.state
scheduler.wake(blocked)
p scheduler.value(blocked)
begin
  IndusScheduler.new.join(blocked)
rescue ThreadError => error
  puts error.message
end
self_joiner = nil
self_joiner = scheduler.add(Fiber.new { scheduler.join(self_joiner) })
begin
  scheduler.join(self_joiner)
rescue ThreadError => error
  puts error.message
end
