# String and Integer ruby/spec baseline

Compiler revision: `397804f`.

These are full runs over the existing extracted examples, compared against CRuby.
Each suite used two workers, a 64 MB heap, and the runner's per-example limits.

| Suite | PASS | FAIL | REJECT | ERROR | HARNESS-SKEW | Total |
|---|---:|---:|---:|---:|---:|---:|
| String | 340 | 197 | 779 | 193 | 314 | 1823 |
| Integer | 149 | 57 | 165 | 35 | 116 | 522 |

HARNESS-SKEW means the extracted program itself did not pass under CRuby. It is
excluded from the scored denominator: 1509 String examples and 406 Integer examples.

## Classification limitation

This limitation applies to the recorded revision. The runner now classifies native
execution failures, signals and timeouts as ERROR, covered by eight classifier tests.
The counts above have not been rerun with that fix.

Do not interpret the recorded REJECT count as a safe refusal count. The old runner detected compiler
exceptions by a Ruby stack-frame pattern. Exceptions from executing native code
through `Metal.run` match that pattern too. Of the reported REJECT rows, 388 String
and 89 Integer rows cite `metal.rb` at `run`; these need runtime-error classification
and investigation, not treatment as unsupported syntax.

A PASS count is an observation at this revision, not an improvement claim. Earlier
reported counts have not been rerun on a matched compiler/extraction/environment
baseline, so this measurement alone cannot establish a regression or attribute one.

## Reproduce

Given extracted examples in `build/rubyspec-ex-string` and
`build/rubyspec-ex-integer`:

```sh
RUBYSPEC_JOBS=2 tools/rubyspec/run-indus.sh build/rubyspec-ex-string build/rubyspec-indus-string.tsv
RUBYSPEC_JOBS=2 tools/rubyspec/run-indus.sh build/rubyspec-ex-integer build/rubyspec-indus-integer.tsv
```

Keep result manifests separate from any concurrent session's outputs. Runtime crashes
and wrong answers take precedence over adding missing methods. Rerun with the corrected
classifier before publishing a refusal-versus-error comparison.
