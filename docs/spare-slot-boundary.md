# Compiler spare slots are not Ruby instance variables

Ruby does not reserve the `@__` or `@__spare` prefixes. A user field with either
prefix must remain visible and must not be mistaken for compiler storage.

Previously, ordinary `instance_variables` removed every `@__` field. Reflective
classes also identified spare storage by its spelling: a real `@__spare0` could
be omitted from the reflection table and overwritten when a new field claimed
a spare. The regression program reproduces both wrong answers on the parent.

`Klass` now records its spare names and base explicitly. Spare names are not Ruby
instance-variable names. Reservation, resident-compiler claims, reflection-table
construction, and dynamic claims use that metadata, not a user-name prefix.
Claiming a spare replaces its physical name and removes it from the unclaimed
list. Existing offsets, four-slot capacity, dynamic field types, and exhaustion
behavior are retained. Inherited layouts copy their existing spare metadata;
singleton layouts share it with their physical field array.

Checks:

- `test/programs/ivar_internal_prefix.rb`: ordinary enumeration, reflective reads
  and writes, user names resembling spares, new dynamic names, and collection.
- `test/host/spare_slots_test.rb`: offsets, metadata, inherited copies, repeated
  reservation, and exhaustion.
- Existing reflective and resident `class_eval` tests remain CRuby comparisons.

This fixes a real Ruby reflection/storage collision. It is not yet a generic
native-field facility: native fields will additionally need type decisions that
are independent of reflective Ruby fields, all relevant introspection paths,
real native method bodies, and a justified lifetime. No OpenSSL classes or
compatibility claims are added here. Existing limitations around nil/unset
reflection and execution-ordered class mutation are not resolved by this change.
