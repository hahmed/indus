# Single-native-thread Monitor. Ownership follows the active Fiber, not the
# native thread. No switch/allocation occurs between checking and taking it.
class ThreadError < StandardError
end

class Monitor
  def initialize
    @owner = nil
    @depth = 0
  end

  def try_enter
    owner = Fiber.current
    return false if @depth != 0 && @owner.record != owner.record
    @owner = owner
    @depth += 1
    true
  end
  alias try_mon_enter try_enter

  def enter
    unless try_enter
      raise NotImplementedError, "contended Monitor.enter requires scheduling; not supported yet"
    end
    nil
  end
  alias mon_enter enter

  def mon_check_owner
    unless mon_owned?
      raise ThreadError, "current fiber not owner"
    end
    nil
  end

  def exit
    mon_check_owner
    @depth -= 1
    @owner = nil if @depth == 0
    nil
  end
  alias mon_exit exit

  def mon_locked? = @depth != 0
  def mon_owned? = @depth != 0 && @owner.record == Fiber.current.record

  def synchronize
    enter
    begin
      yield
    ensure
      exit
    end
  end
  alias mon_synchronize synchronize

  def new_cond
    raise NotImplementedError, "Monitor condition variables require scheduling; not supported yet"
  end
end

module MonitorMixin
  def initialize
    super
    mon_initialize
  end

  def mon_initialize
    @mon_data ||= nil
    raise ThreadError, "already initialized" unless @mon_data.nil?
    @mon_data = Monitor.new
  end

  def mon_try_enter = @mon_data.try_enter
  def try_mon_enter = @mon_data.try_enter
  def mon_enter = @mon_data.enter
  def mon_exit = @mon_data.exit
  def mon_locked? = @mon_data.mon_locked?
  def mon_owned? = @mon_data.mon_owned?
  def mon_check_owner = @mon_data.mon_check_owner
  def new_cond = @mon_data.new_cond

  def mon_synchronize
    @mon_data.enter
    begin
      yield
    ensure
      @mon_data.exit
    end
  end
  def synchronize
    @mon_data.enter
    begin
      yield
    ensure
      @mon_data.exit
    end
  end
end
