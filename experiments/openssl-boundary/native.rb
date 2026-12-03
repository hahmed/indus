# Host ABI experiment only: Ruby/Fiddle drives real libcrypto, not openssl.so.
# Not an Indus implementation or a Rails execution claim.
# Usage: ruby native.rb /absolute/path/to/libcrypto
require "fiddle"

library = Fiddle.dlopen(ARGV.fetch(0))
ptr = Fiddle::TYPE_VOIDP
int = Fiddle::TYPE_INT
size = Fiddle::TYPE_SIZE_T
bind = ->(name, args, result) { Fiddle::Function.new(library[name], args, result) }
store_new = bind.call("X509_STORE_new", [], ptr)
store_paths = bind.call("X509_STORE_set_default_paths", [ptr], int)
store_free = bind.call("X509_STORE_free", [ptr], Fiddle::TYPE_VOID)
digest = bind.call("EVP_Q_digest", [ptr, ptr, ptr, ptr, size, ptr, ptr], int)
sha1 = bind.call("EVP_sha1", [], ptr)
pbkdf2 = bind.call("PKCS5_PBKDF2_HMAC", [ptr, int, ptr, int, int, ptr, int, ptr], int)
compare = bind.call("CRYPTO_memcmp", [ptr, ptr, size], int)

store = store_new.call
raise "X509_STORE_new failed" if store.null?
begin
  raise "default certificate paths failed" unless store_paths.call(store) == 1
ensure
  store_free.call(store)
end
puts "X509 store allocation/default paths/free: pass (not certificate verification)"

# Native buffers deliberately do not depend on a moving managed heap.
output = Fiddle::Pointer.malloc(64, Fiddle::RUBY_FREE)
length = Fiddle::Pointer.malloc(Fiddle::SIZEOF_SIZE_T, Fiddle::RUBY_FREE)
raise "digest failed" unless digest.call(0, "SHA256", 0, "abc", 3, output, length) == 1
raise "wrong digest length" unless length[0, Fiddle::SIZEOF_SIZE_T].unpack1("J") == 32
expected = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
raise "wrong SHA256" unless output[0, 32].unpack1("H*") == expected
puts "SHA256 known-answer: pass"
raise "PBKDF2 failed" unless pbkdf2.call("password", 8, "salt", 4, 1, sha1.call, 20, output) == 1
raise "wrong PBKDF2" unless output[0, 20].unpack1("H*") == "0c60c80f961f0e71f3a9b524af6012062fe037a6"
puts "PBKDF2-HMAC-SHA1 RFC 6070 case 1: pass"
raise "comparison failed" unless compare.call("a\0b", "a\0b", 3) == 0 && compare.call("a\0b", "a\0c", 3) != 0
puts "binary constant-time comparison API: pass (timing not measured)"
