# Settlement audit reproducers

Original audit reference: 6156db0. The wrong answer and refusal below describe
that baseline. The receiver-qualified lookup fix makes both reproducers pass.
The other probes remain controls, not proofs of general correctness.

Run each program separately from the repository root:

```sh
timeout -k 2 10 ruby test/conformance/settlement_audit/forwarded_yielder.rb
timeout -k 2 20 bin/indus test/conformance/settlement_audit/forwarded_yielder.rb
```

Compare stdout and exit status, not the compiler's timing on stderr. Substitute
one of the filenames below to repeat another probe. The original reproducer-only
commit used focused tests; the subsequent lookup fix passed the gates below.

## Verified wrong answer

`forwarded_yielder.rb`: CRuby exits 0 and prints `1`; Indus exits 0 and
prints `2`. Both yielding methods have identical shape and no instance state;
merely defining Second changes First's behavior.

Suspected mechanism: `lib/indus/lower.rb:4644-4645` resolves a receiverless
`visit(&callback)` through `@yielders[n.name]`, then constructs its yield variant
from that unqualified entry. The last same-named class definition supplies the
wrong body. The owner-aware `yielder_for` at line 3786 is not used here.
This is a method-binding wrong answer, not evidence of a type-settlement failure.

## Verified compilation refusal

`no_block_yielder.rb`: CRuby exits 0 and prints `1`; Indus exits 1 with
`undefined method 'visit' for an instance of First`.

Suspected mechanism: the no-block fast path at `lib/indus/lower.rb:1999`
consults the same unqualified registry and requires its owner to match the
receiver. Second's entry displaces First's entry; the fallback cannot bind the
inlined-only yielder. This is an explicit refusal, NOT a silent wrong answer.

## Passing controls (not proofs of general correctness)

| Program | CRuby and Indus stdout | Area |
| --- | --- | --- |
| `inherited_dispatch.rb` | `parent`, `child` | Receiverless virtual call from inherited body |
| `nullable_class_name.rb` | `Integer`, `NilClass` | Class-name folding with nullable parameter |
| `deferred_results.rb` | `ready`, `result`, `true` | Deferred Fiber shared local, ignored then consumed result, deferred identity |

All five programs were executed individually with the bounds above. The passing
controls exited 0 on both engines. The inherited-dispatch probe also passed when
only Child was instantiated.

## Focused lookup-fix validation

`qualified_yielders.rb` additionally covers unrelated same-named methods,
receiverless and explicit `&callback` calls, inherited yielding methods,
class-qualified aliases, no-block calls, and an ordinary overriding method.
CRuby and Indus print six `1` lines, four `10` lines, and `30`.

Focused differential checks: 30 passed, 0 failed (15 programs, each in normal
and 2 MB heap modes), including all six audit probes and nine existing yielder,
block-forwarding, rescue, and monitor regressions.

Full gates on the lookup fix:

- `test/check`: 698 passed, 0 failed.
- `test/check bench/*.rb`: 156 passed, 0 failed.
- `test/fuzz 100 --seed 7871`: 38 compared, 0 differences.
- Audit probes repeated after gates: 12 passed, 0 failed.

Quiet sequential `bench/quick` measurements (best of three), baseline 2054e38
versus the fix, in milliseconds:

| Benchmark | Baseline | Fix |
| --- | ---: | ---: |
| fib | 15.6 | 15.7 |
| binary_trees | 0.9 | 0.9 |
| tree_walker | 51.5 | 51.1 |

No timing increased by more than 5%. The benchmark checker emitted shell
warnings about ignored null bytes but reported no output differences.

## Unproven hypotheses / remaining scope

- `types.rb:1746-1749` only defers some receiver operations before scalar
  class-name folding; a late widening through another operation might still
  commit too early. The nullable-parameter control does NOT demonstrate this.
- `types.rb:1050-1078` preserves return operands while recomputing unused-result
  flags. The small consumed-result control passes; discovery after a settled
  round remains a stronger case to investigate.
- `lower.rb:4558-4566` recognizes direct Proc/Fiber constructors and known
  block-accepting methods for shared-local analysis. Aliased constructors or
  receivers whose kind is unavailable during lowering remain unproven.
- Receiverless no-block and explicit forwarded-block paths now use the same
  class-qualified resolver. The method-object lookup originally at
  `lower.rb:2456` remains outside this fix; its presence alone is not a verified
  defect.
- The provisional `.value` identity rewrite at `types.rb:1832` is separately
  owned; this audit makes no implementation change or new verification claim
  for it.
