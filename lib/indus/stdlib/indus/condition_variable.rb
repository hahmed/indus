# Cooperative wait protocol: no task can run between queueing, unlocking and
# park, since only park yields. The mutex is reacquired before wait returns.
class IndusConditionVariable
  def initialize(scheduler)
    @scheduler = scheduler
    @waiters = []
    @wait_generations = []
  end

  def wait(mutex, timeout = nil)
    raise NotImplementedError, "condition-variable timeouts require timers; not supported yet" unless timeout.nil?
    raise ThreadError, "mutex belongs to another scheduler" unless mutex.scheduler.equal?(@scheduler)
    raise ThreadError, "condition wait requires mutex ownership" unless mutex.__condition_owned?
    task = @scheduler.current_task
    @waiters << task
    @wait_generations << task.wait_generation + 1
    depth = mutex.__condition_release
    begin
      @scheduler.park
    ensure
      mutex.__condition_reacquire(depth)
    end
    self
  end

  def signal
    until @waiters.empty?
      break if @scheduler.wake_registered(@waiters.shift, @wait_generations.shift)
    end
    self
  end

  def broadcast
    until @waiters.empty?
      @scheduler.wake_registered(@waiters.shift, @wait_generations.shift)
    end
    self
  end
end
