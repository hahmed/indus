def worker(value, own, parent)
  GC.start
  value + 1
end
root = __mmap(4096)
child = __mmap(4096)
stack = __mmap(65536)
__gc_stack_add(root + 176, 0)
__gc_stack_add(child + 176, 0)
__st(child, child)
__st(child + 8, root)
__st(child + 16, __context_entry(:worker))
__st(child + 64, __gbase)
__st(child + 88, __context_bootstrap)
__st(child + 96, stack + 65536)
saved = 123.to_s + "-held"
before = __handle(saved)
puts __context_switch(root, child, 41)
puts saved
puts before != __handle(saved)
puts __ld(child + 200)
__gc_stack_remove(child + 176)
__gc_stack_remove(root + 176)
__munmap(stack, 65536)
__munmap(child, 4096)
__munmap(root, 4096)
