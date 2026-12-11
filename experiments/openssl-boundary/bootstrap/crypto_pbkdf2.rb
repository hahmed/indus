# RFC 6070 case 1, through the entry point used by key generation.
require "openssl"

actual = OpenSSL::PKCS5.pbkdf2_hmac("password", "salt", 1, 20, OpenSSL::Digest::SHA1.new)
raise "PBKDF2-HMAC-SHA1" unless actual.unpack1("H*") == "0c60c80f961f0e71f3a9b524af6012062fe037a6"
puts "OpenSSL PBKDF2 entry point: ok"
