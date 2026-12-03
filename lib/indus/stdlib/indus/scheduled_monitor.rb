require "monitor"

class IndusScheduledMonitor < Monitor
  attr_reader :scheduler
  def initialize(scheduler)
    super()
    @scheduler = scheduler
    @waiters = []
    @wait_generations = []
  end

  def enter
    until try_enter
      task = @scheduler.current_task
      @waiters << task
      @wait_generations << task.wait_generation + 1
      @scheduler.park
    end
    nil
  end
  alias mon_enter enter

  def exit
    super
    unless mon_locked?
      until @waiters.empty?
        break if @scheduler.wake_registered(@waiters.shift, @wait_generations.shift)
      end
    end
    nil
  end
  alias mon_exit exit

  def __condition_owned? = mon_owned?

  def __condition_release
    mon_check_owner
    depth = 0
    while mon_owned?
      self.exit
      depth += 1
    end
    depth
  end

  def __condition_reacquire(depth)
    raise ThreadError, "invalid monitor condition depth" if depth <= 0
    depth.times { self.enter }
    nil
  end

  def synchronize
    self.enter
    begin
      yield
    ensure
      self.exit
    end
  end
  alias mon_synchronize synchronize
end
