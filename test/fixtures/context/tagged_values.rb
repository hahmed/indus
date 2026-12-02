root = __mmap(4096)
__gc_stack_add(root + 176, 0)
child = 0
callback = ->(input) do
  GC.start
  puts input
  received = __context_yield_value(child, ["yielded", 7])
  GC.start
  puts received
  "result-" + received.to_s
end
child = __context_from_closure_value(callback, root, 65536)
p __context_resume_value(root, child, 123.to_s + "-input")
GC.start
puts __context_resume_value(root, child, 99)
__context_release(child)
__gc_stack_remove(root + 176)
__munmap(root, 4096)
