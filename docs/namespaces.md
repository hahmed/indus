# Qualified class and module identity

Class/module registry keys are qualified Ruby names, not their last component.
`Outer::Digest`, `Outer::Digest::Digest`, and `Other::Digest` are distinct entries.
Object's top-level namespace is canonicalized without an `Object::` prefix.
There is no additional runtime constant table or object representation.

`Namespaces` indexes declarations and rewrites statically resolved references to
canonical names before ordinary lowering. Lexical scopes are a separate stack:
opening `Outer::Inner` does not implicitly open `Outer` for unqualified lookup.
Superclass headers resolve outside the new class and exclude its new binding,
so `class Digest < Digest` can inherit from the enclosing Digest rather than
itself. Headers see declarations available at their source position, not a
same-name class declared later. Known inherited constants and class references
use the indexed hierarchy.
Explicit root scalar references retain their root qualification.

Finite class-family expansion consults the same index, restricted to declarations
available at its source position. It then emits ordinary qualified declarations;
namespace normalization runs independently before generated-reference validation.
This supports nested wrapper families without assuming the final namespace
component is globally unique.

Scalar constant slots still use existing scoped global storage. Constant owner
parsing uses the final separator; constant lists include direct class/module
children without accidentally listing their grandchildren. Known scoped class
const_get results preserve class identity instead of reading an absent scalar
slot; unproven scoped lookups and block arguments refuse.

The thread prelude declares Thread::Mutex and makes Mutex its alias, matching
CRuby's canonical name. Nested classes retain declaration order when hoisted,
so a later top-level scheduled lock can inherit from that earlier nested class.

## Refusal boundaries

- Single-assignment, unconditional aliases to declared classes/modules can resolve
  statically, including the stdlib's `Thread::Mutex = Mutex`. References before
  alias registration or before its target declaration refuse.
- Conditional class aliases refuse: a name in an untaken branch is not an
  existing class merely because its target is known.
- Replacing a declared class/module with a scalar constant, or changing a
  namespace's class/module kind, refuses rather than retaining stale metadata.
- Qualified class intrinsic overrides currently refuse rather than bypassing
  user code with a metadata shortcut. Native value superclasses are outside
  finite class-family elaboration.
- This is not execution-timed require, arbitrary runtime constant mutation,
  general dynamic class-valued storage, or native-extension initialization.
- Existing bounded scalar-bootstrap and class-family hook/effect restrictions
  remain in force. A proper namespace identity does not make an unsupported
  native superclass or wrapper operation available.

Regression programs compare namespace collisions, generated class names and
superclasses, nested same-name inheritance, Object reopening, lexical versus
qualified reopening, inherited class references, scalar constant scopes, and
collection against CRuby.
