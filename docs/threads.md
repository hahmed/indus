# Cooperative Thread API: explicit opt-in

`require "indus/threads"` selects a bounded Thread implementation over the
compiled Fiber scheduler. Without this require, the existing eager Thread
subset remains unchanged. This is not native parallelism or preemptive Ruby
thread scheduling.

Supported:

- Deferred `Thread.new` with a block, zero or one argument, and zero or one
  plain block parameter. The block runs when the scheduler is driven, not
  during construction.
- Stable `Thread.current` identity for main and scheduled tasks.
- `Thread#join` returns the same Thread wrapper. Root joins drive scheduler
  steps; task joins park until completion and wake on target completion.
- `Thread#value` joins and returns the final block result, including nil.
  Intermediate yields are not completion values. Repeated joins/values work.
- Target exceptions propagate through join/value after the target's ensure
  clauses run. Self-join and no-progress deadlock raise ThreadError.
- `Thread.pass` returns nil. In the root it runs one scheduler step; in a task
  it yields cooperatively and returns the task to the ready queue.

Boundaries:

- Initialize the Thread runtime and spawn tasks from the root Fiber only.
  Spawning from a task or foreign Fiber refuses before child-stack allocation.
  First use from a foreign Fiber also refuses rather than adopting that Fiber
  as the runtime root. Ordinary nested Fibers retain their enclosing Thread
  identity after root initialization.
- Join timeouts, cancellation, native parallelism, preemption, timers, and
  thread-local/fiber-local storage APIs are unsupported. Unsupported syntax
  and methods may refuse compilation. Do not depend on OS-thread scheduling.
- Main does not automatically drain outstanding tasks at program exit. Join
  tasks whose completion is required; joining main refuses.
- Loading this API does not make ordinary Mutex/Monitor contention block or
  expose a public Thread::ConditionVariable. The internal scheduler's lock and
  condition-variable protocols remain separate APIs.
- Task records are retained for the scheduler's lifetime. Abandoned suspended
  stacks are not reclaimed automatically; this is not a bounded-memory,
  long-running executor. Standalone execution remains unvalidated.

Focused validation: `test/thread-api` compares ordinary Ruby fixtures against
CRuby and compiles them with the opt-in prepended, in normal and 2 MB heap modes.
It also checks unsupported operations fail rather than crash or time out.
`ruby test/host/thread_value_readiness_test.rb` checks provisional receiver
binding and the eager value identity rewrite.
