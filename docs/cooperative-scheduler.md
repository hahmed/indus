# Internal cooperative scheduler

`indus/scheduler` is an experimental scheduling mechanism over ordinary Fibers,
not the public Thread implementation and not a native-thread scheduler.

A scheduler owns a FIFO ready queue. Add a fresh Fiber from the scheduler's root
context; `step` resumes one ready task and `run` drains the queue. A task that
uses ordinary Fiber.yield returns to the queue. A task calling `park` instead
becomes blocked and is not runnable until `wake(task)` succeeds. Duplicate wakeups
return false and do not duplicate queue entries. Foreign-scheduler wakeups refuse.

Lock, condition and join queues pair each task with the generation of its next
park. Each park advances that generation; a queued wake succeeds only for its
matching generation while the task is blocked. Thus a stale notification cannot
wake a later unrelated wait or consume a condition signal intended for another
waiter. Direct `wake(task)` deliberately targets the task's current wait.
Task and generation queues are advanced together without yielding between them.

`join(task)` returns the completed task and propagates its exception. In the
root it drives scheduler steps until that target completes; from an active task
it parks on the target's completion queue. Completion wakes all joiners.
`value(task)` returns the final Fiber result, not an intermediate yielded value.
Self-join, foreign-scheduler join and no-progress deadlock are rejected. These
are internal primitives; `require "indus/threads"` selects the separate bounded
Thread.new/join/value interface described in [threads.md](threads.md).

Task transitions:

- ready -> running on step
- running -> ready on ordinary yield
- running -> blocked on park
- blocked -> ready on wake
- running -> done on completion or exception

Exceptions are retained on the task; run propagates them after restoring the
root context. An empty queue with blocked tasks reports a deadlock, preserving
those tasks so a caller can inspect/wake them. Empty step returns nil.

Constraints:

- Run/step/add belong to the creator's root Fiber. Tasks must also be created
  in that root, matching the current Fiber resumer restriction.
- Scheduling is cooperative; there is no preemption, timer, I/O polling,
  native parallelism or cancellation. The opt-in Thread wrapper has the same
  cooperative and root-only spawning constraints.
- Task handles are internal. Do not mutate their state externally or resume
  their Fibers outside the scheduler.
- The scheduler retains task records for its lifetime, including completed
  records. It is not yet a bounded-memory long-running executor.
- `scheduler.mutex` and `scheduler.monitor` create scheduler-aware subclasses
  that reuse Mutex/Monitor ownership. Their contended acquisition parks the
  current task. Release wakes one waiter; acquisition always rechecks ownership.
  Recursive Monitor release wakes only when its depth reaches zero. Spurious
  wakeups are safe. Plain Mutex/Monitor instances still refuse blocking.
- A root Fiber can acquire an uncontended scheduled lock but cannot park on a
  contended one. Run tasks or release the owner rather than blocking the root.
- `scheduler.condition_variable` supplies wait(lock), signal and broadcast.
  Wait requires ownership of a lock from the same scheduler. It queues before
  release, parks, and reacquires in ensure before returning the condition object.
  For recursive Monitors it releases and restores the complete entry depth.
  Signals wake one parked waiter; broadcasts wake all. A signaled task may still
  block while reacquiring its lock. As with native condition variables, use a
  predicate loop: spurious wakes are permitted.
- Condition-variable timeouts explicitly refuse before changing ownership;
  timers, asynchronous cancellation and the public Thread::ConditionVariable
  interface are not implemented.
- Programs that never add a task can still refuse compilation because the
  scheduler's empty task containers have no inferred element type. Host Ruby
  and a compiled scheduler with an established task type support empty queues.
  The opt-in Thread wrapper does not remove this inference limitation.

Host tests: `ruby test/host/scheduler_test.rb`.
Compiled CRuby comparisons: `test/check test/programs/scheduler_*.rb`.
