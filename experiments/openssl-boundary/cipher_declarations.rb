# Declaration-only integration probe, not OpenSSL initialization or encryption.
# Supply an installed openssl gem's unchanged lib/openssl/cipher.rb.
require_relative "../../lib/indus"

path = ARGV.fetch(0) { abort "usage: ruby #{__FILE__} /path/to/openssl/cipher.rb" }
source = File.read(path)
probe = <<~RUBY
  puts OpenSSL::Cipher::AES.name
  puts OpenSSL::Cipher::AES256.name
RUBY
warn "declaration-only: no OpenSSL extension initialization or crypto calls"
unit = Indus.compile(source + "\n" + probe, file: path)
Indus::Metal.run(unit)
