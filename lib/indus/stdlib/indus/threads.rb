# Explicit cooperative Thread API; no native parallelism or timer support.
$__thread_runtime = nil
require_relative "scheduler"

class Thread
  def initialize(task, runtime)
    @task = task
    @runtime = runtime
  end

  def self.current
    __thread_runtime.current
  end

  def self.pass
    __thread_runtime.pass
  end

  def join(timeout = nil)
    raise NotImplementedError, "Thread.join timeouts are not supported" unless timeout.nil?
    raise ThreadError, "cannot join the main thread" if @task.nil?
    @runtime.scheduler.join(@task)
    self
  end

  def value
    join
    @task.result
  end
end

class IndusThreadRuntime
  attr_reader :scheduler
  def initialize
    raise ThreadError, "Thread runtime must be initialized in the root fiber" unless Fiber.current.parent.nil?
    @scheduler = IndusScheduler.new
    @main = Thread.new(nil, self)
  end

  def check_spawn
    @scheduler.check_root
  end

  def spawn(fiber, input)
    task = @scheduler.add(fiber)
    task.input = input
    thread = Thread.new(task, self)
    task.thread = thread
    thread
  end

  def current
    task = @scheduler.active_task
    task.nil? ? @main : task.thread
  end

  def pass
    if @scheduler.active_task.nil?
      @scheduler.step
    else
      @scheduler.current_task
      Fiber.yield
    end
    nil
  end
end

def __thread_runtime
  if $__thread_runtime.nil?
    $__thread_runtime = IndusThreadRuntime.new
  end
  $__thread_runtime
end

def __thread_check_spawn
  __thread_runtime.check_spawn
end

def __thread_spawn(fiber, input)
  __thread_runtime.spawn(fiber, input)
end
