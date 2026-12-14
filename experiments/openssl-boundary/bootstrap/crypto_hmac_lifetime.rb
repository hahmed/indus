# Sustained-lifetime original-HMAC verification (runs unchanged under CRuby 4.0.9 and Indus).
require "openssl"

expected_sha1 = "effcdf6ae5eb2fa2d27416d5f184df9c259a7c79"
expected_sha256 = "bff1492078d66e00e4918d69fb250c72825385e6a9d883edefa3403248499068"

# 1. Live alias and independent dup copy held across heavy churn and GC.
kept = OpenSSL::HMAC.new("Jefe", "SHA1")
kept << "what do ya want "
aliased = kept

orig = OpenSSL::HMAC.new("Jefe", "SHA1")
orig << "what do ya want "
copied = orig.dup
orig << "diverged"
orig = nil

# 2. Sustained one-shot calls well past the legacy 4096-node (~1361 call) ceiling.
i = 0
while i < 5000
  actual = OpenSSL::HMAC.hexdigest("SHA1", "Jefe", "what do ya want for nothing?")
  raise "one-shot SHA1 mismatch" unless actual == expected_sha1
  i += 1
end

# 3. Sustained reused-instance calls well past the legacy 4096-node (~4083 call) ceiling.
reused = OpenSSL::HMAC.new("\0\xffk", "SHA256")
i = 0
while i < 5000
  reused.reset
  reused << "\0\x80data\0"
  actual = reused.hexdigest
  raise "reused SHA256 mismatch" unless actual == expected_sha256
  i += 1
end

# 4. Sustained copy churn (independent native contexts, reclaimed by GC).
base = OpenSSL::HMAC.new("Jefe", "SHA1")
base << "what do ya want "
i = 0
while i < 1000
  tmp = base.dup
  tmp << "for nothing?"
  raise "dup churn mismatch" unless tmp.hexdigest == expected_sha1
  i += 1
end

GC.start

# 5. Verify live alias and independent copy survived all churn and GC intact.
aliased << "for nothing?"
raise "aliased HMAC mismatch" unless aliased.hexdigest == expected_sha1

copied << "for nothing?"
raise "copied HMAC mismatch" unless copied.hexdigest == expected_sha1

puts "OpenSSL HMAC sustained lifetime: 11000 ops + alias + dup ok"
