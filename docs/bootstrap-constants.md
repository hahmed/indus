# Bounded class-body constant registration

A standalone `const_set` in a class or module body can use the existing
constant declaration path when its name and scalar value are known at compile
time. Literal-array `each` blocks containing only these registrations are
unrolled using the class macro's compile-time environment:

```ruby
class Settings
  const_set(:ANSWER, 42)
  %w[FIRST SECOND].each do |name|
    const_set(name, name)
    const_set("#{name}_ENABLED", true)
  end
end
```

The initializer becomes an ordinary constant write; scoped lookup, inherited
lookup, managed String roots and reflection reuse existing constant machinery.
This does not introduce a runtime constant table or interpreter.

Boundaries:

- Standalone class/module-body statements only; receiver absent or `self`.
- Names are ASCII constant identifiers, given as compile-time Strings/Symbols.
- Values are compile-time integers, Strings, Symbols, booleans or nil.
- Literal-array loops need one plain parameter and only registration statements.
- Redefinition, class/module-name shadowing and colliding namespace leaf names
  refuse. The existing flat class registry cannot safely disambiguate the latter.
- Programs using this feature refuse constant hooks/overrides, freezing, Array
  reopening/mutation, and unsupported computed metaprogramming that might install
  constant hooks. The freezing check is intentionally whole-program and conservative.
- Runtime names/values, class-valued registration, anonymous-class generation,
  and using const_set as an expression are not implemented by this slice.

This is a scalar bootstrap prerequisite, **not OpenSSL wrapper compatibility**.
The wrapper's Class.new/define_method/const_set pattern still requires class
identity, method closure and registration support. Native-backed resource
lifetime is an independent requirement.

Validation: `test/check test/programs/bootstrap_const_set.rb` compares against
CRuby in normal and small heaps. `ruby test/host/bootstrap_const_set_test.rb`
checks explicit refusals, including side-effecting arguments that must not execute
when compilation refuses.
