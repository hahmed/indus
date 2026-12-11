# Original Ruby entry points: initialization errors, independent state and byte transport.
require "openssl"

begin
  OpenSSL::Digest.new("NO_SUCH_DIGEST")
  raise "unknown digest was accepted"
rescue OpenSSL::Digest::DigestError => error
  raise "lookup error message" unless error.message.start_with?("unsupported digest algorithm: NO_SUCH_DIGEST")
end

begin
  OpenSSL::Digest.new("MD4")
  raise "unavailable provider was accepted"
rescue OpenSSL::Digest::DigestError => error
  raise "provider error message" unless error.message == "Digest initialization failed: initialization error"
end

begin
  OpenSSL::Digest.new("MD5\0")
  raise "NUL algorithm was accepted"
rescue ArgumentError => error
  raise "NUL error message" unless error.message == "string contains null byte"
end

first = OpenSSL::Digest::MD5.new
second = OpenSSL::Digest::SHA256.new
raise "MD5 size" unless first.digest_length == 16
raise "SHA256 block size" unless second.block_length == 64
raise "SHA256 name" unless second.name == "SHA256"
10.times do
  raise "empty bytes" unless first.hexdigest("") == "d41d8cd98f00b204e9800998ecf8427e"
  GC.start
  raise "NUL bytes" unless first.hexdigest("\0") == "93b885adfe0da089cdf634904fd59f71"
  raise "binary bytes" unless first.hexdigest("\x00\x01\x7f\x80\xff") == "feea43e9b76fc31c34bcec403dcc4bf8"
  raise "independent SHA256" unless second.hexdigest("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
end
puts "OpenSSL digest errors and state: ok"
