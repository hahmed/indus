# Real X509 initialization failure + explicit constructor cleanup in compiled code.
# Not Ruby OpenSSL compatibility; the class and release counter are proof fixtures.
require_relative "../../lib/indus"

crypto = Indus::Native::Library.new(ARGV.fetch(0))
libc = Indus::Native::Library.new(RUBY_PLATFORM.include?("darwin") ? "/usr/lib/libSystem.B.dylib" : "libc.so.6")
registry = Indus::Native::Registry.new
[
  [:malloc, libc, "malloc", [:size_t], :pointer],
  [:free, libc, "free", [:pointer], :void],
  [:store, crypto, "X509_STORE_new", [], :pointer],
  [:load_file, crypto, "X509_STORE_load_file", [:pointer, :pointer], :int32],
  [:release, crypto, "X509_STORE_free", [:pointer], :void],
  [:next_error, crypto, "ERR_get_error", [], :size_t],
  [:clear_errors, crypto, "ERR_clear_error", [], :void],
].each do |key, library, symbol, arguments, result|
  registry.bind(key, library: library, symbol: symbol, arguments: arguments, result: result)
end

source = <<~'RUBY'
  class FailingCertificateStore
    def initialize(path)
      @address = __native_call(:store)
      raise "store allocation failed" if @address == 0
      begin
        GC.start
        result = __native_call(:load_file, @address, path)
        raise "expected native load failure" unless result == 0
        # Capture the queue immediately, before cleanup or another crypto call.
        error_code = __native_call(:next_error)
        raise "missing native error" if error_code == 0
        while __native_call(:next_error) != 0
        end
        raise "certificate load failed"
      ensure
        close
      end
    end

    def close
      if @address != 0
        __native_call(:release, @address)
        @address = 0
        $store_releases += 1
      end
    end
  end

  $store_releases = 0
  __native_call(:clear_errors)
  path = __native_call(:malloc, 64)
  raise "path allocation failed" if path == 0
  begin
    # /dev/null is not a directory: this cannot be a valid certificate file.
    filename = "/dev/null/indus-certificate.pem\0"
    filename.bytesize.times { |i| __st8(path, i, filename.getbyte(i)) }
    failed = false
    begin
      FailingCertificateStore.new(path)
    rescue RuntimeError => error
      raise "exception changed" unless error.message == "certificate load failed"
      failed = true
    end
    raise "unexpected constructor success" unless failed
    raise "store release count" unless $store_releases == 1
    raise "undrained native error queue" unless __native_call(:next_error) == 0
  ensure
    __native_call(:free, path)
  end
  puts "real X509 load failure: constructor cleanup, exception preserved, error queue drained"
RUBY
Indus::Metal.run(Indus.compile(source, native: registry))
