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
