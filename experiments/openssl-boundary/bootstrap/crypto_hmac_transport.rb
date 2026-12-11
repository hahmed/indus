# Original public wrappers, with pinned CRuby 4.0.9/OpenSSL 3.5.5 as separate recorder.
require "openssl"

raise "RFC 2202 SHA1" unless OpenSSL::HMAC.hexdigest("SHA1", "Jefe", "what do ya want for nothing?") == "effcdf6ae5eb2fa2d27416d5f184df9c259a7c79"
raise "literal empty key/data" unless OpenSSL::HMAC.hexdigest("SHA256", "", "") == "b613679a0814d9ec772f95d778c35fc5ff1697c493715653c6c712144292c5ad"
raise "empty key" unless OpenSSL::HMAC.hexdigest("SHA256", "", "data") == "e528c4d99e6177f5841f712a143b90843299a4aa181a06501422d9ca862bd2a5"
raise "empty data" unless OpenSSL::HMAC.hexdigest("SHA256", "key", "") == "5d5d139563c95b5967b9bd9a8c9b233a9dedb45072794cd232dc1b74832607d0"

empty = "x"[1, 0]
GC.start
raise "constructed empty key/data" unless OpenSSL::HMAC.hexdigest("SHA256", empty, empty) == "b613679a0814d9ec772f95d778c35fc5ff1697c493715653c6c712144292c5ad"
empty_hmac = OpenSSL::HMAC.new(empty, "SHA256")
raise "empty update self" unless empty_hmac.update(empty).equal?(empty_hmac)
GC.start
raise "constructed empty update" unless empty_hmac.hexdigest == "b613679a0814d9ec772f95d778c35fc5ff1697c493715653c6c712144292c5ad"

key = "\0\xffk"
data = "\0\x80data\0"
raise "binary/NUL key and data" unless OpenSSL::HMAC.hexdigest("SHA256", key, data) == "bff1492078d66e00e4918d69fb250c72825385e6a9d883edefa3403248499068"
raise "binary result wrapper" unless OpenSSL::HMAC.digest("SHA256", key, data).bytes == [0xbf, 0xf1, 0x49, 0x20, 0x78, 0xd6, 0x6e, 0x00, 0xe4, 0x91, 0x8d, 0x69, 0xfb, 0x25, 0x0c, 0x72, 0x82, 0x53, 0x85, 0xe6, 0xa9, 0xd8, 0x83, 0xed, 0xef, 0xa3, 0x40, 0x32, 0x48, 0x49, 0x90, 0x68]

hmac = OpenSSL::HMAC.new("Jefe", "SHA1")
raise "update self" unless hmac.update("what do ya want ").equal?(hmac)
raise "append self" unless (hmac << "for nothing?").equal?(hmac)
raise "incremental" unless hmac.hexdigest == "effcdf6ae5eb2fa2d27416d5f184df9c259a7c79"
raise "repeat result" unless hmac.hexdigest == "effcdf6ae5eb2fa2d27416d5f184df9c259a7c79"
raise "inspect alias" unless hmac.inspect == "effcdf6ae5eb2fa2d27416d5f184df9c259a7c79"
raise "to_s alias" unless hmac.to_s == "effcdf6ae5eb2fa2d27416d5f184df9c259a7c79"
raise "reset self" unless hmac.reset.equal?(hmac)
hmac << "what do ya want for nothing?"
i = 0
while i < 12
  Array.new(100000, i)
  GC.start
  i += 1
end
raise "native context after GC" unless hmac.hexdigest == "effcdf6ae5eb2fa2d27416d5f184df9c259a7c79"
puts "OpenSSL HMAC public transport: 17 checks ok"
