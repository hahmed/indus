# RFC 2202 case 2, through the original Ruby HMAC wrapper used by signing.
require "openssl"

actual = OpenSSL::HMAC.hexdigest("SHA1", "Jefe", "what do ya want for nothing?")
raise "HMAC-SHA1" unless actual == "effcdf6ae5eb2fa2d27416d5f184df9c259a7c79"
puts "OpenSSL HMAC entry point: ok"
