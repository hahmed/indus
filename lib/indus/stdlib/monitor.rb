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
