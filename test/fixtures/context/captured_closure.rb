def install_capture(record)
  saved = 321.to_s + "-capture"
  callback = -> { saved }
  __context_capture(record, callback)
end
record = __mmap(4096)
__gc_stack_add(record + 176, 0)
install_capture(record)
before = __ld(record + 256)
GC.start
captured = __ld(record + 256)
puts captured != before
puts __ld(__ld(captured) - 8)
__gc_stack_remove(record + 176)
__munmap(record, 4096)
