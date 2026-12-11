# Ordinary OpenSSL entry points used by digesting and key derivation.
# No replacement algorithm or direct native-call acceptance shortcut.
require "openssl"

raise "MD5" unless OpenSSL::Digest::MD5.hexdigest("abc") == "900150983cd24fb0d6963f7d28e17f72"
raise "SHA1" unless OpenSSL::Digest::SHA1.hexdigest("abc") == "a9993e364706816aba3e25717850c26c9cd0d89d"
raise "SHA256" unless OpenSSL::Digest::SHA256.hexdigest("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
puts "OpenSSL digest entry points: ok"
