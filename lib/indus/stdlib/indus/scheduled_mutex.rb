# Ownership and non-recursion are inherited from Mutex. Only scheduling policy
# differs; unscheduled Mutex instances retain their explicit blocking refusal.
require "thread"

class IndusScheduledMutex < Mutex
  attr_reader :scheduler
  def initialize(scheduler)
    super()
    @scheduler = scheduler
    @waiters = []
  end

  def lock
    raise ThreadError, "deadlock; recursive locking" if owned?
    until try_lock
      task = @scheduler.current_task
      @waiters << task
      @scheduler.park
    end
    self
  end

  def unlock
    super
    until @waiters.empty?
      break if @scheduler.wake(@waiters.shift)
    end
    self
  end

  def __condition_owned? = owned?

  def __condition_release
    self.unlock
    1
  end

  def __condition_reacquire(depth)
    raise ThreadError, "invalid mutex condition depth" unless depth == 1
    self.lock
    nil
  end

  def synchronize
    self.lock
    begin
      yield
    ensure
      self.unlock
    end
  end
end
