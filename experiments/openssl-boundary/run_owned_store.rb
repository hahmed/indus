# Real libcrypto run-owned root; no public close shim or native extension loading.
# Optional `fail` argument raises from a later constant initializer (expected exit 1).
require_relative "../../lib/indus"

library = Indus::Native::Library.new(ARGV.fetch(0))
registry = Indus::Native::Registry.new
{
  store: ["X509_STORE_new", [], :pointer],
  paths: ["X509_STORE_set_default_paths", [:pointer], :int32],
  parameters: ["X509_STORE_get0_param", [:pointer], :pointer],
  release: ["X509_STORE_free", [:pointer], :void],
}.each do |key, (symbol, arguments, result)|
  registry.bind(key, library: library, symbol: symbol, arguments: arguments, result: result)
end
registry.root(:default_store, allocate: :store, release: :release)

source = <<~'RUBY'
  class RunOwnedStore
    def initialize
      @address = __native_root_allocate(:default_store)
      raise "store allocation failed" if @address == 0
    end

    def configure
      raise "default paths failed" unless __native_call(:paths, @address) == 1
    end

    def check
      raise "missing verification parameters" if __native_call(:parameters, @address) == 0
    end
  end

  module StoreRoots
    DEFAULT_STORE = RunOwnedStore.new
  end
  StoreRoots::DEFAULT_STORE.configure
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
