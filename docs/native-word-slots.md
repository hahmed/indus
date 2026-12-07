# Explicit native-word slots

An opt-in native registry can give a declared Ruby class internal word storage:

```ruby
registry.words(:DigestStateProof, :context, :algorithm)
```

Inside that class's instance methods (and inherited methods):

```ruby
def initialize(context, algorithm)
  __native_word_set(:context, context)
  __native_word_set(:algorithm, algorithm)
end

def context_word
  __native_word_get(:context)
end
```

The registry names a class identity, not an imported class or superclass. The
class must actually be declared. Registration is immutable after compilation
seals the registry. Duplicate layouts, duplicate/inherited slot names, invalid
identifiers, undeclared classes, unregistered slots, dynamic slot names, blocks,
wrong arity, non-instance use, and explicit other receivers refuse.

## Representation

Slots occupy ordinary typed object words with compiler-only names that are not
Ruby instance-variable names. Subclasses inherit their offsets; singleton
layouts share them. Get/set lower to existing field instructions. No new object
header, allocation ledger, collector, or native-call ABI is introduced.

A word starts at zero and has the fixed unboxed Integer representation. Stores
must settle to exactly `:int`: nil, booleans, floats, managed references, tagged
values and boxed integers are not accepted. Native words do not participate in
Ruby field-type widening, including a reflective class's all-dynamic Ruby
fields. The existing GC consequently does not scan them as managed references.

Ruby `@context` is independent of the internal `:context` word. Ordinary
`instance_variables` and runtime reflection tables omit native words. Literal
Ruby ivar access uses Ruby names and cannot address these internal identifiers.
This does not repair pre-existing Ruby reflection limitations such as nil versus
unset or validation of arbitrary invalid ivar-name strings.

## Ownership is deliberately separate

This is an unsafe storage primitive, like the explicit native-call boundary. It
neither validates an integer as a live C address nor grants ownership. It must
not contain a managed object address, and does not pin managed objects. There is
no automatic release, adoption, transfer, finalization, or method compatibility.
Copying these words is not a native-object clone; an adapter needing copy
semantics must implement them explicitly.

The Digest experiment uses borrowed handles whose registered run roots own the
allocations until run end. Those handles must not be manually freed or used
after run cleanup. This primitive does not enforce that protocol; the explicit
adapter remains responsible for it. Arbitrary escaping native instances still
need a justified lifecycle before exposure as a Ruby-compatible API.

## Evidence

`test/host/native_words_test.rb` exercises actual generated execution, reflective
Ruby fields, inherited methods, zero initialization, and registration/use/type
refusals. `experiments/openssl-boundary/digest_state.rb` uses internal words for
real libcrypto contexts/descriptors across pressured collection while a separate
Ruby `@context` is assigned a String. Hashes, snapshots, reset, provider errors,
and four-byte final-output length checks remain unchanged.

This is not `OpenSSL::Digest`, native extension loading, or Rails boot. Native
execution evidence remains in-process arm64 Darwin.
