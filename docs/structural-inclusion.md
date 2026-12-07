# Closed inclusion hooks alongside deprecation declarations

The real OpenSSL Marshal Ruby wrapper uses a small inclusion protocol:

```ruby
def self.included(base)
  base.extend(ClassMethods)
end
```

Indus already lowered this pattern into ordinary class methods. A blanket
mutation-hook refusal in deprecation validation prevented that existing path
from composing with Cipher's unobserved deprecated constant declaration.

`ModuleHooks.extensions` is now the shared structural proof used by both passes.
It accepts exactly one required parameter and a nonempty sequence of literal
module extensions on that parameter. Blocks, optional/rest/keyword/block
parameters, reassignment, unrelated effects, and dynamic arguments do not pass.
Only a completely recognized hook is consumed structurally. Duplicate hook
definitions refuse instead of selecting the first one and ignoring the rest.

Deprecation validation still checks the hook's constant references and rejects
include/extend/append_features/extend_object overrides. It does not generally
permit arbitrary hooks merely because the method is named included.

## Bounded clients

When deprecation metadata is present, the client must have one original class
declaration, no explicit superclass, one single-argument structural include
whose hook performs exactly one extension, and no additional explicit extension. Reopenings, repeated structural includes,
multi-argument includes, subclasses, and competing extensions refuse. These
restrictions avoid pretending that a flattened method table models arbitrary
singleton ancestry, extension deduplication, and ordering.

The hook must precede its include. Its extension module must also be declared
before the include, exactly once, and contain only instance-method definitions.
Later hook definitions, reopened extension modules, and nested mixin effects
refuse rather than being applied retroactively.

The original declaration counts are recorded before Lower merges reopenings;
checking only the merged class would silently miss this boundary.

This does not implement all Concern behavior or general inclusion effects.
Those require a source-ordered ancestry representation, not progressively more
special cases in a flattened method table.

## Unchanged-source integration

```
ruby experiments/openssl-boundary/ruby_wrappers.rb /path/to/openssl/lib/openssl
```

The probe reads the complete installed Marshal and Cipher Ruby wrappers unchanged.
An explicitly named proof envelope supplies new/to_der, exercising the actual
Marshal _load/_dump methods. It also prints generated AES class names. Output
matches CRuby 4.0.9 running the same OpenSSL 4.0.0 Ruby source and proof body.

This is Ruby wrapper composition and Cipher declaration evidence only. The proof
envelope echoes bytes; it is not native DER parsing, a fabricated OpenSSL class,
or an implementation of cryptography. The probe does not initialize openssl.so,
execute require "openssl", run Rails, or establish native superclass compatibility.
