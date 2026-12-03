# Compiled in-process libcrypto proof. Host Ruby binds symbols only; crypto calls
# and native resource management execute in generated arm64 code.
require_relative "../../lib/indus"

crypto = Indus::Native::Library.new(ARGV.fetch(0))
libc = Indus::Native::Library.new(RUBY_PLATFORM.include?("darwin") ? "/usr/lib/libSystem.B.dylib" : "libc.so.6")
registry = Indus::Native::Registry.new
[
  [:malloc, libc, "malloc", [:size_t], :pointer],
  [:free, libc, "free", [:pointer], :void],
  [:cleanse, crypto, "OPENSSL_cleanse", [:pointer, :size_t], :void],
  [:store, crypto, "X509_STORE_new", [], :pointer],
  [:paths, crypto, "X509_STORE_set_default_paths", [:pointer], :int32],
  [:release_store, crypto, "X509_STORE_free", [:pointer], :void],
  [:sha1, crypto, "EVP_sha1", [], :pointer],
  [:pbkdf2, crypto, "PKCS5_PBKDF2_HMAC", [:pointer, :int32, :pointer, :int32, :int32, :pointer, :int32, :pointer], :int32],
  [:digest, crypto, "EVP_Q_digest", [:pointer, :pointer, :pointer, :pointer, :size_t, :pointer, :pointer], :int32],
].each do |key, library, symbol, arguments, result|
  registry.bind(key, library: library, symbol: symbol, arguments: arguments, result: result)
end
# PKCS5_PBKDF2_HMAC actually has EIGHT C arguments, not nine. EVP_Q_digest
# likewise has seven. A separate real nine-argument fixture is required.
source = <<~'RUBY'
  def copy_bytes(destination, input)
    i = 0
    while i < input.bytesize
      __st8(destination, i, input.getbyte(i))
      i += 1
    end
  end

  def hex_bytes(address, length)
    digits = "0123456789abcdef"
    output = ""
    i = 0
    while i < length
      byte = __ld8(address, i)
      output << digits[(byte >> 4), 1]
      output << digits[(byte & 15), 1]
      i += 1
    end
    output
  end

  input = __native_call(:malloc, 64)
  raise "malloc failed" if input == 0
  begin
    output = __native_call(:malloc, 64)
    raise "malloc failed" if output == 0
    begin
      lengths = __native_call(:malloc, 8)
      raise "malloc failed" if lengths == 0
      begin
        retained = "retained-managed-root"
        copy_bytes(input, "SHA256\0abcpasswordsalt")
        GC.start
        status = __native_call(:digest, 0, input, 0, input + 7, 3, output, lengths)
        raise "digest failed" unless status == 1
        GC.start
        raise "wrong digest size" unless __ld(lengths) == 32
        actual = hex_bytes(output, 32)
        raise "SHA256 known answer" unless actual == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        copy_bytes(input, "BADBAD\0")
        status = __native_call(:digest, 0, input, 0, input + 7, 3, output, lengths)
        raise "unknown digest was accepted" unless status == 0
        GC.start
        copy_bytes(input, "SHA256\0abcpasswordsalt")
        md = __native_call(:sha1)
        status = __native_call(:pbkdf2, input + 10, 8, input + 18, 4, 1, md, 20, output)
        raise "PBKDF2 failed" unless status == 1
        GC.start
        raise "PBKDF2 known answer" unless hex_bytes(output, 20) == "0c60c80f961f0e71f3a9b524af6012062fe037a6"
        status = __native_call(:pbkdf2, input + 10, 8, input + 18, 4, 0, md, 20, output)
        raise "zero iterations accepted" unless status == 0
        status = __native_call(:pbkdf2, input + 10, 8, input + 18, 4, 2, md, 20, output)
        raise "PBKDF2 case 2 failed" unless status == 1
        raise "PBKDF2 case 2 known answer" unless hex_bytes(output, 20) == "ea6c014dc72d6f8ccd1ed92ace1d41f0d8de8957"
        raise "retained root" unless retained == "retained-managed-root"
        store = __native_call(:store)
        raise "store allocation failed" if store == 0
        begin
          raise "default paths failed" unless __native_call(:paths, store) == 1
        ensure
          __native_call(:release_store, store)
        end
        puts "compiled SHA256/PBKDF2/X509: pass"
      ensure
        __native_call(:free, lengths)
      end
    ensure
      __native_call(:cleanse, output, 64)
      __native_call(:free, output)
    end
  ensure
    __native_call(:cleanse, input, 64)
    __native_call(:free, input)
  end
RUBY
Indus::Metal.run(Indus.compile(source, native: registry))
