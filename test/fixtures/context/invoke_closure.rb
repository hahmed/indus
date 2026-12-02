def make_context(parent)
  prefix = 123.to_s + "-captured"
  amount = 7
  callback = ->(value) do
    GC.start
    puts prefix
    value + amount
  end
  __context_from_closure(callback, parent, 65536)
end
root = __mmap(4096)
__gc_stack_add(root + 176, 0)
child = make_context(root)
GC.start
puts __context_resume(root, child, 35)
__context_release(child)
__gc_stack_remove(root + 176)
__munmap(root, 4096)
