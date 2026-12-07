# Execute the unchanged Marshal wrapper plus Cipher declarations together.
# Not OpenSSL native initialization, DER parsing, encryption, or Rails boot.
require_relative "../../lib/indus"

library = ARGV.fetch(0) { abort "usage: ruby #{__FILE__} /path/to/openssl/lib/openssl" }
source = %w[marshal.rb cipher.rb].map { |file| File.read(File.join(library, file)) }.join("\n")
source += <<~'RUBY'
  class WrapperDerEnvelope
    include OpenSSL::Marshal
    def initialize(bytes)
      @bytes = bytes
    end
    def to_der
      @bytes
    end
  end
  puts WrapperDerEnvelope._load("encoded-payload")._dump(0)
  puts OpenSSL::Cipher::AES.name
  puts OpenSSL::Cipher::AES256.name
RUBY
warn "Ruby wrapper proof only: Marshal composition and Cipher declarations; no native OpenSSL initialization"
Indus::Metal.run(Indus.compile(source))
