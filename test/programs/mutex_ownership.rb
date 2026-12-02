require "thread"
alias_mutex = Thread::Mutex.new
p alias_mutex.try_lock
alias_mutex.unlock
mutex = Mutex.new
p mutex.locked?
p mutex.owned?
p mutex.lock.equal?(mutex)
p mutex.try_lock
begin
  mutex.lock
rescue ThreadError
  puts "recursive lock refused"
end
fiber = Fiber.new do
  GC.start
  p mutex.locked?
  p mutex.owned?
  p mutex.try_lock
  begin
    mutex.unlock
  rescue ThreadError
    puts "wrong owner refused"
  end
  Fiber.yield
  p mutex.try_lock
  p mutex.owned?
  mutex.unlock
end
fiber.resume
p mutex.owned?
p mutex.unlock.equal?(mutex)
GC.start
fiber.resume
p mutex.locked?
begin
  mutex.unlock
rescue ThreadError
  puts "unlocked mutex refused"
end
abandoned = Mutex.new
Fiber.new { abandoned.lock }.resume
GC.start
3.times { Fiber.new { p abandoned.try_lock }.resume }
p abandoned.locked?
