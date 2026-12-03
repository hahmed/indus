require "thread"
puts Mutex.name
puts Thread::Mutex.name
puts Mutex.new.class.name
puts Thread::Mutex.new.class.name
p Mutex == Thread::Mutex
puts Thread.const_get(:Mutex).name
klass = Thread.const_get(:Mutex)
puts klass.new.class.name
mutex = Mutex.new
p mutex.try_lock
p mutex.owned?
mutex.unlock
p mutex.locked?
