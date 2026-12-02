require "thread"
mutex = Mutex.new
p mutex.synchronize { 42 }
p mutex.synchronize { puts "nil result" }
p mutex.locked?
begin
  mutex.synchronize { raise "release" }
rescue RuntimeError => error
  puts error.message
end
p mutex.locked?
mutex.lock
begin
  mutex.synchronize { puts "incorrect entry" }
rescue ThreadError
  puts "recursive synchronize refused"
end
p mutex.owned?
mutex.unlock
p mutex.locked?
require "monitor"
monitor = Monitor.new
p mutex.synchronize { monitor.synchronize { 7 } }
p monitor.synchronize { mutex.synchronize { 9 } }
