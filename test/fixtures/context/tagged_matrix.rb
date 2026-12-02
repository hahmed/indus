root = __mmap(4096)
__gc_stack_add(root + 176, 0)
[nil, true, false, 1.25, { "x" => 7 }].each do |value|
  callback = ->(value) { GC.start; value }
  child = __context_from_closure_value(callback, root, 65536)
  p __context_resume_value(root, child, value)
  __context_release(child)
end
__gc_stack_remove(root + 176)
__munmap(root, 4096)
