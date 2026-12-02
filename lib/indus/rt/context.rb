# Internal raw-word contexts. Records and stacks are outside the moving heap.
# Layout shared with Indus::Context; these are not public Ruby Fiber objects.
def __context_create(entry, parent, usable)
  raise ArgumentError, "context stack size must be positive" if usable <= 0
  # 64 KB guards are multiples of both supported 4 KB and 16 KB page sizes.
  size = ((usable + 65535) / 65536) * 65536
  total = size + 131072
  stack = __mmap(total)
  if __sys_mprotect(stack, 65536, 0) != 0
    __munmap(stack, total)
    raise RuntimeError, "context lower guard failed"
  end
  if __sys_mprotect(stack + 65536 + size, 65536, 0) != 0
    __munmap(stack, total)
    raise RuntimeError, "context upper guard failed"
  end
  record = __mmap(4096)
  __st(record, record)
  __st(record + 8, parent)
  __st(record + 16, entry)
  __st(record + 64, __gbase)
  __st(record + 88, __context_bootstrap)
  __st(record + 96, stack + 65536 + size)
  __st(record + 224, stack)
  __st(record + 232, total)
  __st(record + 240, parent)
  __gc_stack_add(record + 176, 0)
  record
end

def __context_validate_resume(own, target, mode)
  raise RuntimeError, "context transfer mode mismatch" if __ld(target + 248) != mode
  raise RuntimeError, "cannot resume current context" if own == target
  raise RuntimeError, "context belongs to another resumer" if __ld(target + 240) != own
  state = __ld(target + 200)
  raise RuntimeError, "cannot resume completed context" if state == 1
  raise RuntimeError, "cannot resume running context" if state == 2
  0
end

def __context_resume(own, target, word)
  __context_validate_resume(own, target, 0)
  __context_switch(own, target, word)
end

def __context_resume_value(own, target, value)
  __context_validate_resume(own, target, 1)
  __context_switch_value(own, target, value)
end

def __context_validate_yield(own, mode)
  raise RuntimeError, "context transfer mode mismatch" if __ld(own + 248) != mode
  parent = __ld(own + 240)
  raise RuntimeError, "cannot yield without a resumer" if parent == 0
  raise RuntimeError, "only a running context can yield" if __ld(own + 200) != 2
  raise RuntimeError, "resumer is not suspended" if __ld(parent + 200) != 3
  parent
end

def __context_yield(own, word)
  parent = __context_validate_yield(own, 0)
  __context_switch(own, parent, word)
end

def __context_yield_value(own, value)
  parent = __context_validate_yield(own, 1)
  __context_switch_value(own, parent, value)
end

def __context_release(record)
  state = __ld(record + 200)
  raise RuntimeError, "cannot release live context" if state == 2 || state == 3
  stack = __ld(record + 224)
  total = __ld(record + 232)
  raise RuntimeError, "context does not own a stack" if stack == 0
  __gc_stack_remove(record + 176)
  __munmap(stack, total)
  __munmap(record, 4096)
  0
end
