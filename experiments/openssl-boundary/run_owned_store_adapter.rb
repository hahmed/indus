# Explicit experimental native-feature adapter, compiled as Ruby by Indus.
# Not an OpenSSL::X509::Store compatibility implementation.
class RunOwnedStore
  attr_reader :verify_callback, :error, :error_string, :chain

  def initialize
    address = __native_root_allocate(:default_store)
    raise "store allocation failed" if address == 0
    __native_word_set(:address, address)
    __native_call(:set_callback, address, __native_callback(:verify))
    @verify_callback = nil
    @error = nil
    @error_string = nil
    @chain = nil
  end

  def set_default_paths
    raise "default paths failed" unless __native_call(:paths, __native_word_get(:address)) == 1
    nil
  end

  def check
    raise "store ivars" unless instance_variables == [:@verify_callback, :@error, :@error_string, :@chain]
    address = __native_word_get(:address)
    raise "missing verification parameters" if __native_call(:parameters, address) == 0
    raise "callback not installed" unless __native_call(:get_callback, address) == __native_callback(:verify)
  end
end
