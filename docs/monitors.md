# Monitor: single-native-thread subset

`require "monitor"` exposes a compiled Monitor implementation. It uses the
active Fiber as its owner and tracks recursive entry depth. This is not a
native-thread mutex: programs mixing this implementation with the current
eager Thread.new model refuse compilation through their Fiber dependency.

Supported methods: `try_enter`, `enter`, `exit`, `mon_locked?`, `mon_owned?`,
`mon_check_owner`, `synchronize`, and the corresponding mon/try_mon aliases.
Wrong-owner exit raises ThreadError. Synchronize preserves the block result
and releases its acquired depth on exceptions. A failed acquisition does not
release the existing owner's lock.

Contended `enter` raises an explicit NotImplementedError: there is no scheduler
to block and wake the caller yet. `try_enter` correctly returns false under
contention. `new_cond` refuses for the same scheduling limitation.
Thread::ConditionVariable is not implemented. Do not use this subset as a
substitute for native-thread synchronization.

Classes may include MonitorMixin for delegated ownership/query methods and
`synchronize`/`mon_synchronize`. Its default initializer accepts no arguments;
a custom initializer must call `mon_initialize` itself. Reinitialization raises
ThreadError. Extending existing objects, duplication-specific initialization,
and condition variables remain unsupported.

Indus's standard-library implementations resolve before INDUS_LOAD_PATH so a
host installation's native extension wrapper cannot shadow them. Additional
user and application dependencies still resolve through INDUS_LOAD_PATH.

The owner is retained as a typed Fiber reference, not just a raw stack address:
a completed owner's unmapped stack address must never confer ownership on a
new Fiber that happens to receive the same address.

Tests: `ruby test/host/monitor_test.rb` and
`test/check test/programs/monitor_*.rb`.
