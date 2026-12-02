def worker(value, own, parent)
  saved = 321.to_s + "-child"
  before = __handle(saved)
  received = __context_yield(own, value + 1)
  puts saved
  puts before != __handle(saved)
  GC.start
  received + 2
end
root = __mmap(4096)
__gc_stack_add(root + 176, 0)
child = __context_create(__context_entry(:worker), root, 65536)
saved = 123.to_s + "-parent"
before = __handle(saved)
puts __context_resume(root, child, 41)
GC.start
puts __context_resume(root, child, 40)
puts saved
puts before != __handle(saved)
puts __ld(child + 200)
__context_release(child)
__gc_stack_remove(root + 176)
__munmap(root, 4096)
