def worker(value, own, parent)
  GC.start
  value + 1
end
root = __mmap(4096)
__gc_stack_add(root + 176, 0)
child = __context_create(__context_entry(:worker), root, 65536)
saved = 123.to_s + "-held"
before = __handle(saved)
puts __context_resume(root, child, 41)
puts saved
puts before != __handle(saved)
puts __ld(child + 200)
begin
  __context_resume(root, child, 99)
rescue RuntimeError => error
  puts error.message
end
__context_release(child)
__gc_stack_remove(root + 176)
__munmap(root, 4096)
