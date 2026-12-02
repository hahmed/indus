# Internal cooperative scheduler

`indus/scheduler` is an experimental scheduling mechanism over ordinary Fibers,
not the public Thread implementation and not a native-thread scheduler.

A scheduler owns a FIFO ready queue. Add a fresh Fiber from the scheduler's root
context; `step` resumes one ready task and `run` drains the queue. A task that
uses ordinary Fiber.yield returns to the queue. A task calling `park` instead
becomes blocked and is not runnable until `wake(task)` succeeds. Duplicate wakeups
return false and do not duplicate queue entries. Foreign-scheduler wakeups refuse.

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
  native parallelism, cancellation, or public Thread integration.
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
- Condition-variable release/park/reacquire and public Thread integration remain
  unimplemented. Lock wait queues are not a substitute for those protocols.

Host tests: `ruby test/host/scheduler_test.rb`.
Compiled CRuby comparisons: `test/check test/programs/scheduler_*.rb`.
