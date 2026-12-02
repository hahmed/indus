# Bounded stackful Fibers; scheduling and transfer use the internal context ABI.
class FiberError < StandardError
end

$__fiber_current = nil

class Fiber
  attr_reader :record, :parent
  attr_accessor :error

  def initialize(record, parent)
    @record = record
    @parent = parent
    @alive = true
    @error = nil
  end

  def self.current
    if $__fiber_current.nil?
      record = __mmap(4096)
      __gc_stack_add(record + 176, 0)
      __st(record + 200, 2)
      $__fiber_current = Fiber.new(record, nil)
    end
    $__fiber_current
  end

  def alive? = @alive

  def resume(value = nil)
    owner = Fiber.current
    raise FiberError, "dead fiber called" unless @alive
    raise FiberError, "attempt to resume the current fiber" if self.equal?(owner)
    raise FiberError, "changing a Fiber's resumer is not supported yet" if @parent.record != owner.record
    raise FiberError, "attempt to resume a running fiber" if __ld(@record + 200) == 2
    $__fiber_current = self
    begin
      result = __context_resume_value(owner.record, @record, value)
    ensure
      $__fiber_current = owner
    end
    if __ld(@record + 200) == 1
      @alive = false
      __context_release(@record)
      @record = 0
    end
    raise @error unless @error.nil?
    result
  end

  def self.yield(value = nil)
    current = Fiber.current
    parent = current.parent
    raise FiberError, "attempt to yield on a not resumed fiber" if parent.nil?
    $__fiber_current = parent
    begin
      result = __context_yield_value(current.record, value)
    ensure
      $__fiber_current = current
    end
    result
  end
end

def __fiber_invoke(callback, value)
  __to_dyn(callback.call(value))
rescue Exception => error
  Fiber.current.error = error
  __to_dyn(nil)
end

def __fiber_wrap(record, parent)
  Fiber.new(record, parent)
end
