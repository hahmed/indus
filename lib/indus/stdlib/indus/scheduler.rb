# Cooperative mechanism only; this is not the public Thread implementation.
require "thread"
require_relative "scheduled_mutex"
require_relative "scheduled_monitor"
require_relative "condition_variable"

class IndusTask
  attr_reader :fiber, :scheduler, :joiners, :join_generations
  attr_accessor :state, :error, :result, :wait_generation, :thread, :input
  def initialize(fiber, scheduler)
    @fiber = fiber
    @scheduler = scheduler
    @state = :ready
    @error = nil
    @result = nil
    @joiners = []
    @join_generations = []
    @wait_generation = 0
    @input = nil
    @thread = nil
  end

  def add_joiner(task)
    @joiners << task
    @join_generations << task.wait_generation + 1
    nil
  end
end

class IndusScheduler
  def active_task = @active
  def initialize
    @root = Fiber.current
    @ready = []
    @tasks = []
    @active = nil
    @blocked = 0
  end

  def add(fiber)
    check_root
    raise ThreadError, "cannot add a dead fiber" unless fiber.alive?
    @tasks.each do |existing|
      raise ThreadError, "fiber already scheduled" if existing.fiber.equal?(fiber)
    end
    task = IndusTask.new(fiber, self)
    @tasks << task
    @ready << task
    task
  end

  def step
    check_root
    return nil if @ready.empty?
    task = @ready.shift
    raise ThreadError, "invalid ready task" unless task.state == :ready
    @active = task
    task.state = :running
    begin
      task.result = task.fiber.resume(task.input)
      task.input = nil
      unless task.fiber.alive?
        task.state = :done
      end
    rescue Exception => error
      task.error = error
      task.state = :done
    ensure
      @active = nil
    end
    if task.state == :running
      task.state = :ready
      @ready << task
    end
    if task.state == :done
      until task.joiners.empty?
        wake_registered(task.joiners.shift, task.join_generations.shift)
      end
    end
    task
  end

  def run
    check_root
    until @ready.empty?
      task = step
      raise task.error unless task.error.nil?
    end
    raise ThreadError, "scheduler deadlock: all remaining tasks are blocked" if @blocked != 0
    nil
  end

  def join(task)
    raise ThreadError, "task belongs to another scheduler" unless task.scheduler.equal?(self)
    if @root.equal?(Fiber.current)
      until task.state == :done
        progress = step
        raise ThreadError, "scheduler deadlock while joining task" if progress.nil?
      end
    else
      active = current_task
      raise ThreadError, "task cannot join itself" if active.equal?(task)
      until task.state == :done
        task.add_joiner(active)
        park
      end
    end
    raise task.error unless task.error.nil?
    task
  end

  def value(task)
    join(task)
    task.result
  end

  def mutex
    check_root
    IndusScheduledMutex.new(self)
  end

  def monitor
    check_root
    IndusScheduledMonitor.new(self)
  end

  def condition_variable
    check_root
    IndusConditionVariable.new(self)
  end

  def current_task
    task = @active
    raise ThreadError, "park outside an active task" if task.nil?
    raise ThreadError, "park from another fiber" unless task.fiber.equal?(Fiber.current)
    task
  end

  # Queued notifications identify one park, never a subsequent wait.
  def wake_registered(task, generation)
    raise ThreadError, "task belongs to another scheduler" unless task.scheduler.equal?(self)
    return false unless task.wait_generation == generation
    wake(task)
  end

  def park
    task = current_task
    task.wait_generation += 1
    task.state = :blocked
    @blocked += 1
    Fiber.yield
    nil
  end

  def wake(task)
    raise ThreadError, "task belongs to another scheduler" unless task.scheduler.equal?(self)
    return false unless task.state == :blocked
    task.state = :ready
    @blocked -= 1
    @ready << task
    true
  end

  def check_root
    raise ThreadError, "scheduler must run in its root fiber" unless @root.equal?(Fiber.current)
    nil
  end
end
