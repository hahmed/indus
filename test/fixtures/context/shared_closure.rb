root = __mmap(4096)
__gc_stack_add(root + 176, 0)
count = 1
callback = ->(value) { count += value; count }
child = __context_from_closure(callback, root, 65536)
count = 2
GC.start
puts __context_resume(root, child, 40)
puts count
__context_release(child)
__gc_stack_remove(root + 176)
__munmap(root, 4096)
