def inner(value, own, parent)
  saved = 99.to_s + "-deep"
  before = __handle(saved)
  received = __context_yield(own, value + 1)
  puts saved
  puts before != __handle(saved)
  received + 1
end

def outer(value, own, parent)
  saved = 77.to_s + "-outer"
  before = __handle(saved)
  child = __context_create(__context_entry(:inner), own, 65536)
  puts __context_resume(own, child, value)
  received = __context_yield(own, 20)
  puts saved
  puts before != __handle(saved)
  puts __context_resume(own, child, received)
  __context_release(child)
  received + 10
end
root = __mmap(4096)
__gc_stack_add(root + 176, 0)
child = __context_create(__context_entry(:outer), root, 65536)
puts __context_resume(root, child, 10)
GC.start
puts __context_resume(root, child, 30)
__context_release(child)
__gc_stack_remove(root + 176)
__munmap(root, 4096)
