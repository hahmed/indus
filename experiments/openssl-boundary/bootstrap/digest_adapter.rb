# Owned compiler adapter source fragments; original gem Ruby wrappers stay unchanged.
module OpenSSLDigestAdapter
  HELPERS = <<~'RUBY'
    def __indus_digest_copy_input(address, input)
      i = 0
      while i < input.bytesize
        __st8(address, i, __byte_at(input, i))
        i += 1
      end
    end
    def __indus_digest_c_string(address)
      length = 0
      while __ld8(address, length) != 0
        length += 1
      end
      output = __salloc(length)
      i = 0
      while i < length
        __st8(output, i, __ld8(address, i))
        i += 1
      end
      output
    end
  RUBY

  INSTANCE = <<~'RUBY'
    public
    def hexdigest(data = __native_unavailable("Digest#hexdigest without data requires clone"))
      reset
      update(data)
      value = finish
      reset
      value.unpack1("H*")
    end
    def digest(data = __native_unavailable("Digest#digest without data requires clone"))
      reset
      update(data)
      value = finish
      reset
      value
    end
  RUBY

  DIGEST = <<~'RUBY'
    private
    def initialize(name = __native_unavailable("Digest initializer requires algorithm"), data = nil, *rest)
      raise ArgumentError, "wrong number of arguments" unless rest.empty?
      __native_unavailable("Digest initializer data/coercion not yet supported") unless data.is_a?(NilClass)
      __native_unavailable("Digest algorithm coercion not yet supported") unless name.is_a?(String)
      raise ArgumentError, "string contains null byte" if name.include?("\0")
      input = __native_call(:digest_malloc, name.bytesize + 1)
      raise "native Digest input allocation failed" if input == 0
      begin
        __indus_digest_copy_input(input, name)
        __st8(input, name.bytesize, 0)
        status = __native_call(:digest_initialize, __native_word_get(:digest_state), input)
        if status == -1
          __indus_digest_raise("unsupported digest algorithm: #{name}")
        elsif status == -2
          __indus_digest_raise("EVP_MD_CTX_new")
        elsif status != 1
          __indus_digest_raise("Digest initialization failed")
        end
      ensure
        __native_call(:digest_free, input)
      end
      self
    end
    def finish
      address = __native_word_get(:digest_state)
      length = __native_call(:digest_size, address)
      raise RuntimeError, "Digest CTX wasn't initialized!" if length < 0
      raise "native Digest size/state unavailable" if length > 64
      bytes = __native_call(:digest_finish, address)
      __indus_digest_raise("EVP_DigestFinal_ex") if bytes == 0
      begin
        output = __salloc(length)
        i = 0
        while i < length
          __st8(output, i, __ld8(bytes, i))
          i += 1
        end
        output
      ensure
        __native_call(:digest_clear, address)
      end
    end
    def __indus_digest_raise(prefix)
      address = __native_word_get(:digest_state)
      count = __native_call(:digest_error_count, address)
      raise "native Digest error allocation failed" if count < 0
      reason = __indus_digest_c_string(__native_call(:digest_reason, address))
      message = reason.empty? ? prefix : prefix + ": " + reason
      errors = []
      i = 0
      while i < count
        errors << __indus_digest_c_string(__native_call(:digest_error_at, address, i))
        i += 1
      end
      error = OpenSSL::Digest::DigestError.new(message)
      error.instance_variable_set(:@errors, errors)
      raise error
    end
    public
    def update(data)
      __native_unavailable("Digest update coercion not yet supported") unless data.is_a?(String)
      input = __native_call(:digest_malloc, data.bytesize + 1)
      raise "native Digest input allocation failed" if input == 0
      begin
        __indus_digest_copy_input(input, data)
        status = __native_call(:digest_update, __native_word_get(:digest_state), input, data.bytesize)
        raise RuntimeError, "Digest CTX wasn't initialized!" if status == -1
        __indus_digest_raise("EVP_DigestUpdate") if status != 1
      ensure
        __native_call(:digest_free, input)
      end
      self
    end
    alias << update
    def reset
      status = __native_call(:digest_reset, __native_word_get(:digest_state))
      raise RuntimeError, "Digest CTX wasn't initialized!" if status == -1
      __indus_digest_raise("Digest initialization failed.") if status != 1
      self
    end
    def digest_length
      size = __native_call(:digest_size, __native_word_get(:digest_state))
      raise RuntimeError, "Digest CTX wasn't initialized!" if size < 0
      size
    end
    def block_length
      size = __native_call(:digest_block_size, __native_word_get(:digest_state))
      raise RuntimeError, "Digest CTX wasn't initialized!" if size < 0
      size
    end
    def name
      pointer = __native_call(:digest_name, __native_word_get(:digest_state))
      raise RuntimeError, "Digest CTX wasn't initialized!" if pointer == 0
      __indus_digest_c_string(pointer)
    end
  RUBY
end
