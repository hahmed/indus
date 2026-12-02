require "monitor"

class IndusScheduledMonitor < Monitor
  def initialize(scheduler)
    super()
    @scheduler = scheduler
    @waiters = []
  end

  def enter
    until try_enter
      task = @scheduler.current_task
      @waiters << task
      @scheduler.park
    end
    nil
  end
  alias mon_enter enter

  def exit
    super
    unless mon_locked?
      until @waiters.empty?
        break if @scheduler.wake(@waiters.shift)
      end
    end
    nil
  end
  alias mon_exit exit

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
