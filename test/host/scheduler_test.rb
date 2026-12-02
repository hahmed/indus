require "minitest/autorun"
require_relative "../../lib/indus/stdlib/indus/scheduler"

class SchedulerTest < Minitest::Test
  def test_fifo_suspension_and_wakeup
    scheduler = IndusScheduler.new
    events = []
    first = scheduler.add(Fiber.new { events << 1; scheduler.park; events << 3 })
    scheduler.add(Fiber.new { events << 2; assert scheduler.wake(first); refute scheduler.wake(first) })
    scheduler.run
    assert_equal [1, 2, 3], events
    assert_equal :done, first.state
    assert_nil scheduler.step
  end

  def test_deadlock_can_be_reported_without_destroying_blocked_task
    scheduler = IndusScheduler.new
    task = scheduler.add(Fiber.new { scheduler.park })
    assert_raises(ThreadError) { scheduler.run }
    assert_equal :blocked, task.state
    assert scheduler.wake(task)
    scheduler.run
    assert_equal :done, task.state
  end

  def test_wrong_owner_duplicate_and_root_validation
    scheduler = IndusScheduler.new
    fiber = Fiber.new { scheduler.step }
    scheduler.add(fiber)
    assert_raises(ThreadError) { scheduler.add(fiber) }
    assert_raises(ThreadError) { scheduler.run }
    task = scheduler.add(Fiber.new { scheduler.park })
    scheduler.step
    assert_raises(ThreadError) { IndusScheduler.new.wake(task) }
    assert_raises(ThreadError) { scheduler.park }
    scheduler.wake(task)
    scheduler.run
  end

  def test_mutex_waiters_park_and_only_one_wakes_per_release
    scheduler = IndusScheduler.new
    mutex = scheduler.mutex
    events = []
    scheduler.add(Fiber.new { mutex.lock; Fiber.yield; mutex.unlock })
    first = scheduler.add(Fiber.new { mutex.synchronize { events << 1; Fiber.yield } })
    second = scheduler.add(Fiber.new { mutex.synchronize { events << 2 } })
    3.times { scheduler.step }
    assert_equal :blocked, first.state
    assert_equal :blocked, second.state
    assert_empty events
    scheduler.step
    assert_equal :ready, first.state
    assert_equal :blocked, second.state
    scheduler.run
    assert_equal [1, 2], events
    refute mutex.locked?
  end

  def test_monitor_waits_for_outermost_release
    scheduler = IndusScheduler.new
    monitor = scheduler.monitor
    scheduler.add(Fiber.new { monitor.enter; monitor.enter; Fiber.yield; monitor.exit; Fiber.yield; monitor.exit })
    waiter = scheduler.add(Fiber.new { monitor.synchronize { assert monitor.mon_owned? } })
    3.times { scheduler.step }
    assert_equal :blocked, waiter.state
    assert monitor.mon_locked?
    scheduler.run
    assert_equal :done, waiter.state
    refute monitor.mon_locked?
  end

  def test_spurious_wakeup_rechecks_lock_without_duplicate_execution
    scheduler = IndusScheduler.new
    mutex = scheduler.mutex
    mutex.lock
    count = 0
    task = scheduler.add(Fiber.new { mutex.synchronize { count += 1 } })
    scheduler.step
    assert_equal :blocked, task.state
    assert scheduler.wake(task)
    scheduler.step
    assert_equal :blocked, task.state
    assert_equal 0, count
    mutex.unlock
    scheduler.run
    assert_equal 1, count
    refute mutex.locked?
  end

  def test_condition_wait_reacquires_after_signaler_releases_mutex
    scheduler = IndusScheduler.new
    mutex = scheduler.mutex
    condition = scheduler.condition_variable
    events = []
    waiter = scheduler.add(Fiber.new do
      mutex.synchronize do
        events << :waiting
        assert_same condition, condition.wait(mutex)
        assert mutex.owned?
        events << :awake
      end
    end)
    scheduler.add(Fiber.new do
      mutex.synchronize do
        events << :signal
        assert_same condition, condition.signal
        Fiber.yield
        events << :release
      end
    end)
    3.times { scheduler.step }
    assert_equal :blocked, waiter.state # signaled, but now waiting to reacquire
    assert_equal [:waiting, :signal], events
    scheduler.run
    assert_equal [:waiting, :signal, :release, :awake], events
    refute mutex.locked?
  end

  def test_condition_broadcast_and_empty_signals
    scheduler = IndusScheduler.new
    mutex = scheduler.mutex
    condition = scheduler.condition_variable
    assert_same condition, condition.signal
    count = 0
    2.times do
      scheduler.add(Fiber.new { mutex.synchronize { condition.wait(mutex); count += 1 } })
    end
    scheduler.add(Fiber.new { mutex.synchronize { assert_same condition, condition.broadcast } })
    scheduler.run
    assert_equal 2, count
    assert_same condition, condition.broadcast
  end

  def test_condition_restores_full_monitor_recursion
    scheduler = IndusScheduler.new
    monitor = scheduler.monitor
    condition = scheduler.condition_variable
    scheduler.add(Fiber.new do
      monitor.enter
      monitor.enter
      condition.wait(monitor)
      assert monitor.mon_owned?
      monitor.exit
      assert monitor.mon_owned?
      monitor.exit
      refute monitor.mon_locked?
    end)
    scheduler.add(Fiber.new { monitor.synchronize { condition.signal; Fiber.yield } })
    scheduler.run
    refute monitor.mon_locked?
  end

  def test_condition_validation_does_not_unlock_or_enqueue
    scheduler = IndusScheduler.new
    mutex = scheduler.mutex
    condition = scheduler.condition_variable
    assert_raises(ThreadError) { condition.wait(mutex) }
    mutex.lock
    assert_raises(NotImplementedError) { condition.wait(mutex, 0) }
    assert mutex.owned?
    assert_raises(ThreadError) { condition.wait(mutex) } # root cannot park
    assert mutex.owned?
    assert_raises(ThreadError) { IndusScheduler.new.condition_variable.wait(mutex) }
    assert mutex.owned?
    mutex.unlock
    assert_nil scheduler.run
  end

  def test_root_join_drives_progress_and_preserves_result
    scheduler = IndusScheduler.new
    task = scheduler.add(Fiber.new { Fiber.yield; "result" })
    assert_same task, scheduler.join(task)
    assert_equal "result", scheduler.value(task)
    assert_equal :done, task.state
  end

  def test_task_join_parks_and_completion_wakes_all_joiners
    scheduler = IndusScheduler.new
    target = scheduler.add(Fiber.new { Fiber.yield; 42 })
    values = []
    waiters = 12.times.map do
      scheduler.add(Fiber.new { values << scheduler.value(target) })
    end
    13.times { scheduler.step }
    assert waiters.all? { |task| task.state == :blocked }
    scheduler.run
    assert_equal [42] * 12, values
    assert waiters.all? { |task| task.state == :done }
  end

  def test_join_errors_and_deadlock_preserve_task_state
    scheduler = IndusScheduler.new
    failed = scheduler.add(Fiber.new { raise ArgumentError, "failure" })
    assert_raises(ArgumentError) { scheduler.join(failed) }
    assert_raises(ArgumentError) { scheduler.value(failed) }
    blocked = scheduler.add(Fiber.new { scheduler.park })
    assert_raises(ThreadError) { scheduler.join(blocked) }
    assert_equal :blocked, blocked.state
    scheduler.wake(blocked)
    scheduler.join(blocked)
    assert_nil scheduler.value(blocked)
    assert_raises(ThreadError) { IndusScheduler.new.join(blocked) }
    self_joiner = nil
    self_joiner = scheduler.add(Fiber.new { scheduler.join(self_joiner) })
    assert_raises(ThreadError) { scheduler.join(self_joiner) }
  end

  def test_failure_preserves_error_and_restores_root
    scheduler = IndusScheduler.new
    root = Fiber.current
    task = scheduler.add(Fiber.new { raise ArgumentError, "task failed" })
    error = assert_raises(ArgumentError) { scheduler.run }
    assert_equal "task failed", error.message
    assert_equal :done, task.state
    assert_same error, task.error
    assert_same root, Fiber.current
  end
end
