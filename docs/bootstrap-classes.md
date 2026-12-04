# Finite class-family elaboration

A standalone literal-array loop can construct and immediately name a family of
classes. The compiler elaborates the supported loop into ordinary class and
method declarations; generated programs use the existing typed object model.

```ruby
class Family
  def initialize(label, data = nil)
    @label = label
    @data = data
  end
end
%w[First Second].each do |name|
  generated = Class.new(Family) {
    define_method(:initialize, ->(data = nil) { super(name, data) })
  }
  Family.const_set(name, generated)
end
```

Generated classes retain their qualified names, superclass identity, constructors
and normal method behavior. Captured loop values are stored once in internal
GC-visible global slots: repeated method calls share the same captured String,
including mutation and calls after collection. They are not substituted with a
fresh literal on each call. Nested blocks respect parameter shadowing; escaped
closures reuse normal closure lowering.

The four-statement variation used by the Digest wrapper is also recognized:
construct the class; bind `(class << generated; self; end)` to a fresh local;
call that local's `class_eval` with literal `define_method` blocks; register the
class. These singleton methods become ordinary class methods. The Cipher-style
rest-argument constructor and nested inject block are covered separately.

Registration names can interpolate proven String fragments, as in
`const_set("AES#{keylen}", klass)` for a literal `%w[128 192 256]` table.
Each embedded part must be one supported literal String expression after loop
binding substitution. Symbols, numbers, effectful calls, statement sequences,
and block arguments to compile-time String#tr refuse; arbitrary Ruby coercion
or evaluation is not performed by the compiler.

This representation follows the finite-bootstrap elaboration approach described
in Spinel's `src/analyze_ct.c`; no Spinel implementation code is copied. The local
Spinel binary refused the top-level reduced const_set case, so it is not used as
the behavioral oracle. CRuby output is the reference.

## Explicit boundaries

- Literal arrays, one plain loop parameter, standalone top-level or class/module
  body statements, and a declared superclass and target namespace.
- The allocation and registration must be the two loop statements, or the exact
  four-statement singleton-definition form above. No other bootstrap effects.
- Nested target namespaces and superclasses use the shared qualified-name index
  and lexical scopes (see `namespaces.md`). Object itself remains an unsupported
  registration target for this bounded elaboration.
- Methods need literal define_method names and blocks/lambdas. Explicit super,
  defaults and rest arguments reuse ordinary method lowering; implicit super is
  refused because converting it to a normal def would change Ruby behavior.
- Constant references in method/default bodies and nested method definitions
  refuse rather than acquiring the generated class's different lexical scope.
- Captured loop-variable reassignment and overwriting outer locals refuse.
- Hooks, overrides, external metaprogramming, core mutation, freezing, conflicting
  declarations and class references/reflection before registration refuse.
- Constant lookup normalization accepts one literal argument and no block;
  defined? around lookup calls refuses rather than changing a method query into
  a constant query.

The regression programs model declaration mechanics, not cryptographic behavior.
This fixes the reduced class-generation failure and wrapper-shaped examples; it
is not unchanged OpenSSL loading, TLS support or Rails execution.
