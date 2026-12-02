# Mutex: single-native-thread subset

`require "thread"` exposes Mutex and its Thread::Mutex alias. This is a
Fiber-aware lock for the current single-native-thread runtime, not a native
thread synchronization primitive.

Supported:

- `locked?`, `owned?`, `try_lock`, `lock`, `unlock`, and `synchronize`.
- Non-recursive ownership: try_lock returns false on any locked mutex;
  recursive lock raises ThreadError.
- Wrong-owner and unlocked unlock raise ThreadError.
- lock/unlock return the mutex itself. synchronize preserves the block result
  and unlocks on exceptions. A failed acquisition does not run an unlock.
- Ownership survives GC and Fiber suspension. Retaining the owner object
  prevents a reused native stack address from granting ownership to a new Fiber.

Boundaries:

- A contended lock raises an explicit NotImplementedError; blocking and wakeup
  scheduling are not implemented. try_lock correctly reports contention.
- Mutex.sleep refuses without changing ownership. Queue and condition
  variables remain unsupported.
- Mixing lock acquisition with the eager Thread.new model refuses compilation
  through its dependency on Fiber.current. No parallel native-thread safety or
  atomic memory ordering is claimed.
- Loading thread does not turn the eager Thread implementation into a scheduler.

Tests: `ruby test/host/mutex_test.rb` and
`test/check test/programs/mutex_*.rb`.
