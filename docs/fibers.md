# Fibers: bounded support

Indus implements stackful Fibers on arm64 using compiled closures, guarded
native stacks and typed garbage-collector roots. `require "fiber"` selects
this implementation, not a CRuby extension.

Supported:

- `Fiber.new { ... }` with zero or one plain block parameter.
- `resume` and `Fiber.yield` with zero or one value; omitted values are nil.
- Tagged Ruby values across resume, yield and completion.
- `alive?` and stable `Fiber.current` identity, including nested Fibers.
- Captured variables, including shared mutable captures.
- Exceptions propagated to the resumer, with child `ensure` execution and
  restoration of the parent's current context.
- Instance accessors added to Fiber for execution-local application state.

Boundaries:

- Multiple arguments, keywords, nonlocal return/break and more complex block
  parameter forms are not supported. Unsupported forms may refuse compilation.
- A Fiber must be resumed by its creator context. Changing the resumer raises
  an explicit unsupported-operation error.
- Mixing Fibers with the current eager `Thread.new` implementation refuses
  compilation. Thread-local/fiber-local storage APIs are not implemented.
- Transfer, scheduler integration and cancellation are not implemented.
- Completed child stacks are deregistered and unmapped. Abandoned suspended
  Fibers do not yet have automatic stack reclamation; finish Fibers you create.
- The root context remains allocated for the program's lifetime.
- Standalone execution has not yet been validated for this feature.

Run `test/check test/programs/fiber_*.rb` for supported differential programs.
`test/fiber` also includes pending unsupported cases and currently exits
nonzero for those cases; it is not the supported-feature gate.
