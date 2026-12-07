# Stateful libcrypto ownership/ABI proof, NOT a Ruby OpenSSL implementation.
require_relative "../../lib/indus"

crypto = Indus::Native::Library.new(ARGV.fetch(0))
libc = Indus::Native::Library.new(RUBY_PLATFORM.include?("darwin") ? "/usr/lib/libSystem.B.dylib" : "libc.so.6")
registry = Indus::Native::Registry.new
[
  [:malloc, libc, "malloc", [:size_t], :pointer],
  [:free, libc, "free", [:pointer], :void],
  [:fetch, crypto, "EVP_MD_fetch", [:pointer, :pointer, :pointer], :pointer],
  [:release_md, crypto, "EVP_MD_free", [:pointer], :void],
  [:context, crypto, "EVP_MD_CTX_new", [], :pointer],
  [:release_context, crypto, "EVP_MD_CTX_free", [:pointer], :void],
  [:initialize, crypto, "EVP_DigestInit_ex", [:pointer, :pointer, :pointer], :int32],
  [:update, crypto, "EVP_DigestUpdate", [:pointer, :pointer, :size_t], :int32],
  [:copy, crypto, "EVP_MD_CTX_copy_ex", [:pointer, :pointer], :int32],
  [:finish, crypto, "EVP_DigestFinal_ex", [:pointer, :pointer, :pointer], :int32],
  [:next_error, crypto, "ERR_get_error", [], :size_t],
  [:clear_errors, crypto, "ERR_clear_error", [], :void],
].each do |key, library, symbol, arguments, result|
  registry.bind(key, library: library, symbol: symbol, arguments: arguments, result: result)
end
# Release dependent contexts before fetched descriptors, then the native buffer.
registry.root(:buffer, allocate: :malloc, release: :free)
registry.root(:algorithm, allocate: :fetch, release: :release_md)
registry.root(:missing_algorithm, allocate: :fetch, release: :release_md)
registry.root(:state, allocate: :context, release: :release_context)
registry.root(:snapshot, allocate: :context, release: :release_context)
registry.words(:DigestStateProof, :context, :algorithm)

source = <<~'RUBY'
  def copy_bytes(address, bytes)
    bytes.bytesize.times { |i| __st8(address, i, bytes.getbyte(i)) }
  end

  def hex_bytes(address, length)
    digits = "0123456789abcdef"
    output = ""
    length.times do |i|
      byte = __ld8(address, i)
      output << digits[byte >> 4, 1]
      output << digits[byte & 15, 1]
    end
    output
  end

  class DigestStateProof
    def initialize(context, algorithm)
      __native_word_set(:context, context)
      __native_word_set(:algorithm, algorithm)
      reset
    end

    def reset
      raise "digest initialization failed" unless __native_call(:initialize, __native_word_get(:context), __native_word_get(:algorithm), 0) == 1
    end

    def update(address, length)
      raise "digest update failed" unless __native_call(:update, __native_word_get(:context), address, length) == 1
    end

    def ruby_write(name, value)
      instance_variable_set(name, value)
    end

    def snapshot_into(copy, output, length)
      raise "digest copy failed" unless __native_call(:copy, copy, __native_word_get(:context)) == 1
      raise "digest finalization failed" unless __native_call(:finish, copy, output, length) == 1
    end
  end

  buffer = __native_root_allocate(:buffer, 256)
  raise "buffer allocation failed" if buffer == 0
  copy_bytes(buffer, "SHA256\0")
  copy_bytes(buffer + 16, "abc\0d")
  copy_bytes(buffer + 32, "INDUS-NO-SUCH-DIGEST\0")
  __native_call(:clear_errors)
  missing = __native_root_allocate(:missing_algorithm, 0, buffer + 32, 0)
  raise "unexpected algorithm" unless missing == 0
  raise "missing provider error" if __native_call(:next_error) == 0
  while __native_call(:next_error) != 0
  end

  algorithm = __native_root_allocate(:algorithm, 0, buffer, 0)
  raise "SHA256 unavailable" if algorithm == 0
  state = __native_root_allocate(:state)
  copy = __native_root_allocate(:snapshot)
  raise "context allocation failed" if state == 0 || copy == 0
  digest = DigestStateProof.new(state, algorithm)
  raise "native state visible" unless digest.instance_variables.empty?
  digest.ruby_write(:@context, "ordinary Ruby value")
  raise "Ruby ivar hidden" unless digest.instance_variables == [:@context]
  digest.update(buffer + 16, 1)
  GC.start
  digest.update(buffer + 17, 2)

  # EVP_DigestFinal_ex writes unsigned int (4 bytes), NOT size_t (8 bytes).
  8.times { |i| __st8(buffer + 192, i, 165) }
  digest.snapshot_into(copy, buffer + 96, buffer + 192)
  raise "digest length" unless __ld8(buffer + 192, 0) == 32
  3.times { |i| raise "length high bytes" unless __ld8(buffer + 193, i) == 0 }
  4.times { |i| raise "length overrun" unless __ld8(buffer + 196, i) == 165 }
  first = hex_bytes(buffer + 96, 32)
  raise "SHA256 abc mismatch" unless first == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
  puts first

  # Taking a snapshot must not consume or reset the original context.
  20.times do
    garbage = []
    1000.times { |i| garbage << ("pressure-" + i.to_s) }
    GC.start
  end
  digest.update(buffer + 19, 2)
  digest.snapshot_into(copy, buffer + 128, buffer + 192)
  second = hex_bytes(buffer + 128, 32)
  raise "SHA256 abc-NUL-d mismatch" unless second == "9455e32efb2873cf7a2ddbdeb392fa6d40a7514288c856d5efb1d8c6a7d29555"
  puts second

  digest.reset
  digest.update(buffer + 16, 3)
  digest.snapshot_into(copy, buffer + 96, buffer + 192)
  raise "reset mismatch" unless hex_bytes(buffer + 96, 32) == first
  raise "native errors remain" unless __native_call(:next_error) == 0
  puts "incremental/copy/reset/provider/uint32 length: pass"
RUBY
Indus::Metal.run(Indus.compile(source, native: registry))
