# Fiber-aware Mutex for the single-native-thread runtime. Contended blocking
# is an explicit refusal, never successful acquisition or busy-waiting.
class ThreadError < StandardError
end

class Thread
  class Mutex
    def initialize
      @owner = nil
    end

    def locked? = !@owner.nil?
    def owned? = !@owner.nil? && @owner.record == Fiber.current.record

    def try_lock
      return false unless @owner.nil?
      @owner = Fiber.current
      true
    end

    def lock
      raise ThreadError, "deadlock; recursive locking" if owned?
      unless try_lock
        raise NotImplementedError, "contended Mutex.lock requires scheduling; not supported yet"
      end
      self
    end

    def unlock
      raise ThreadError, "Attempt to unlock a mutex which is not locked" if @owner.nil?
      raise ThreadError, "Attempt to unlock a mutex which is locked by another fiber" unless owned?
      @owner = nil
      self
    end

    def synchronize
      self.lock
      begin
        yield
      ensure
        unlock
      end
    end

    def sleep(timeout = nil)
      raise NotImplementedError, "Mutex.sleep requires scheduling; not supported yet"
    end
  end
end

Mutex = Thread::Mutex
