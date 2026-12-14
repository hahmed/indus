# Runs in its OWN preparation subprocess: actual C Init, no computation shortcut.
require "json"
require_relative "provider"

library, profile_file, out = ARGV
profile = HMACProvider.load(profile_file)
_provider, lib = HMACProvider.admit_runtime(profile, library)
p, w, v = Fiddle::TYPE_VOIDP, Fiddle::TYPE_SIZE_T, Fiddle::TYPE_VOID
fn = ->(name, args, result) { Fiddle::Function.new(lib["hc_#{name}"], args, result, need_gvl: true) }
arena = fn.call("open", [], p).call
begin
  owner = fn.call("owner", [p], p).call(arena).to_s
  count = fn.call("method_count", [p], w).call(arena)
  token = fn.call("method_token", [p, w], w)
  name = fn.call("method_name", [p, w], p)
  arity = fn.call("method_arity", [p, w], w)
  first = {}
  methods = count.times.map do |slot|
    address = token.call(arena, slot)
    original = first[address]
    first[address] ||= slot
    {
      owner: owner, name: name.call(arena, slot).to_s, arity: arity.call(arena, slot), slot: slot,
      function_token: "entry_#{first.fetch(address)}", alias_of_slot: original,
    }
  end
  raise "actual Init class/count" unless owner == "OpenSSL::HMAC" && methods.size == 9
  File.write(out, JSON.pretty_generate({
    role: "ACTUAL_original_Init_inventory_NO_persisted_ASLR_addresses",
    methods: methods,
    internal_ivar: {
      id: "EVP_MD_holder", has_at_prefix: false,
      semantics: "native defined-nil field; NO fabricated @EVP_MD_holder or VM reflection promise",
    },
    typed_data: { dmark: 0, destructor: "original ossl_hmac_free", owner: "arena_gc_reclaimed" },
  }))
ensure
  fn.call("close", [p], v).call(arena)
end
