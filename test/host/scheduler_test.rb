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
