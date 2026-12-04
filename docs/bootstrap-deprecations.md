# Statically unobserved constant deprecation

A standalone class/module-body `deprecate_constant` declaration can be compiled
when its targets are known existing own constants and their deprecated status
cannot be observed by supported program operations.

This is **not** a no-op replacement for Module#deprecate_constant. A separate
validation pass records each binding and its declaration, then rejects accesses
to the deprecated binding or descendants, including paths through class aliases,
constant getters, and reopenings after deprecation. Dynamic lookup and opaque
metaprogramming refuse. Hooks, overrides and unstable constant bindings also
refuse. Only validated standalone declarations reach class-body lowering.

The declaration's state can therefore be eliminated like other unobserved state;
there is no runtime warning implementation. Deprecated access refuses even when
CRuby's warning category would currently be disabled. Supporting such access
requires implementing category settings, formatting, overrides and evaluation
order correctly, rather than silently suppressing warnings.

Known-safe reflection such as const_defined? and listing constant names remains
available: it does not expose the deprecation flag. Declaration expressions whose
return value could be observed are outside this bounded form.

## Integration probe

```
ruby experiments/openssl-boundary/cipher_declarations.rb /path/to/openssl/cipher.rb
```

This reads the complete installed Ruby wrapper unchanged and appends two name
queries. The OpenSSL 4.0.0 wrapper's AES and AES256 declaration outputs match
CRuby 4.0.9 with that gem pinned.

**Declaration-only evidence:** the probe does not initialize the OpenSSL native
extension, instantiate a cipher, encrypt data, execute require "openssl", or run
Rails. Native-backed class layout, ownership and compatible methods remain
separate requirements. No wrapper methods or declarations are omitted.
