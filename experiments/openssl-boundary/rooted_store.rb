# Real libcrypto store in an ordinary typed object rooted by a module constant.
# Explicit cleanup proof only: not OpenSSL compatibility or automatic finalization.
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

source = <<~'RUBY'
  class RootedStore
    def initialize
      @address = __native_call(:store)
      raise "X509 store allocation failed" if @address == 0
    end

    def configure
      raise "default trust paths failed" unless __native_call(:paths, @address) == 1
    end

    def check
      raise "missing verification parameters" if __native_call(:parameters, @address) == 0
    end

    def close
      if @address != 0
        __native_call(:release, @address)
        @address = 0
      end
    end
  end

  module StoreRoots
    DEFAULT_STORE = RootedStore.new
  end

  begin
    StoreRoots::DEFAULT_STORE.configure
    30.times do
      garbage = []
      1000.times { |i| garbage << ("pressure-" + i.to_s) }
      GC.start
      StoreRoots::DEFAULT_STORE.check
    end
  ensure
    StoreRoots::DEFAULT_STORE.close
    StoreRoots::DEFAULT_STORE.close
  end
  puts "rooted native store: 30 collections, explicit cleanup"
RUBY
Indus::Metal.run(Indus.compile(source, native: registry))
