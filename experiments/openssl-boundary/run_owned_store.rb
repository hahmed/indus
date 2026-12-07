# Real libcrypto run-owned root; no public close shim or native extension loading.
# Optional `fail` argument raises from a later constant initializer (expected exit 1).
require_relative "../../lib/indus"

library = Indus::Native::Library.new(ARGV.fetch(0))
registry = Indus::Native::Registry.new
{
  store: ["X509_STORE_new", [], :pointer],
  paths: ["X509_STORE_set_default_paths", [:pointer], :int32],
  parameters: ["X509_STORE_get0_param", [:pointer], :pointer],
  set_callback: ["X509_STORE_set_verify_cb", [:pointer, :pointer], :void],
  get_callback: ["X509_STORE_get_verify_cb", [:pointer], :pointer],
  release: ["X509_STORE_free", [:pointer], :void],
}.each do |key, (symbol, arguments, result)|
  registry.bind(key, library: library, symbol: symbol, arguments: arguments, result: result)
end
registry.root(:default_store, allocate: :store, release: :release)
registry.words(:RunOwnedStore, :address)
registry.passthrough(:verify, arguments: [:int32, :pointer], result: :int32)

source = <<~'RUBY'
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

  module StoreRoots
    DEFAULT_STORE = RunOwnedStore.new
  end
  raise "paths return value" unless StoreRoots::DEFAULT_STORE.set_default_paths.nil?
  raise "callback value" unless StoreRoots::DEFAULT_STORE.verify_callback.nil?
  30.times do
    garbage = []
    1000.times { |i| garbage << ("pressure-" + i.to_s) }
    GC.start
    StoreRoots::DEFAULT_STORE.check
  end
  puts "run-owned native store: 30 collections"
RUBY
if ARGV[1] == "fail"
  source += "\nmodule LaterInitializer; VALUE = raise \"later native bootstrap failure\"; end\n"
end
Indus::Metal.run(Indus.compile(source, native: registry))
