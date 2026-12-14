# Single source of truth for pinned Ruby 4.0.9 zlib 3.2.3 C source and libz 1.3.1 provider.
require "digest"
require "fiddle"

module ZlibSourcePins
  GEM_VERSION = "3.2.3".freeze
  ZLIB_VERSION = "1.3.1".freeze
  SOURCE_SHA = "5ed186110605b63cbdfc8f686ebfd925f750dfacef5922480b5ddab596834ed7".freeze
  HEADER_SHA = "8a5579af72ea4f427ff00a4150f0ccb3fc5c1e4379f726e101133b1ab9fc600c".freeze
  PROVIDER_SHA = "d925ce24cd600a73df4940747ef588b3a63b535d5d79b5c85978d1089425932a".freeze
  PROVIDER_COMPILE_FLAGS = 0xa9
  DEFAULT_INCLUDE_DIR = "/opt/homebrew/opt/zlib/include".freeze
  DEFAULT_PROVIDER_LIB = "/opt/homebrew/opt/zlib/lib/libz.1.dylib".freeze
  VENDOR_SOURCE = File.expand_path("vendor/zlib.c", __dir__).freeze
  EXPECTED_MACROS = {
    "HAVE_ZLIB_H" => true,
    "GZIP_SUPPORT" => true,
    "HAVE_CRC32_COMBINE" => true,
    "HAVE_ADLER32_COMBINE" => true,
    "ZLIB_VERSION_1_3_1" => true,
    "GEM_VERSION_3_2_3" => true,
  }.freeze

  def self.verify_source(path = VENDOR_SOURCE)
    actual = Digest::SHA256.file(path).hexdigest
    if actual != SOURCE_SHA
      raise "Zlib source SHA256 mismatch: expected #{SOURCE_SHA}, got #{actual}"
    end
    path
  end

  def self.verify_header(include_dir = DEFAULT_INCLUDE_DIR)
    header_path = File.expand_path("zlib.h", include_dir)
    if !File.file?(header_path)
      raise "pinned zlib.h not found at #{header_path}; SDK 1.2.12 fallback forbidden"
    end
    actual = Digest::SHA256.file(header_path).hexdigest
    if actual != HEADER_SHA
      raise "Zlib header SHA256 mismatch at #{header_path}: expected #{HEADER_SHA}, got #{actual}"
    end
    header_path
  end

  def self.verify_provider(provider_path = DEFAULT_PROVIDER_LIB)
    resolved = File.realpath(provider_path)
    actual_sha = Digest::SHA256.file(resolved).hexdigest
    if actual_sha != PROVIDER_SHA
      raise "Zlib provider SHA256 mismatch at #{resolved}: expected #{PROVIDER_SHA}, got #{actual_sha}"
    end

    handle = Fiddle.dlopen(resolved)
    version = Fiddle::Function.new(handle["zlibVersion"], [], Fiddle::TYPE_VOIDP).call.to_s
    flags = Fiddle::Function.new(handle["zlibCompileFlags"], [], Fiddle::TYPE_ULONG).call
    if version != ZLIB_VERSION
      raise "Zlib provider zlibVersion() mismatch: expected #{ZLIB_VERSION}, got #{version}"
    end
    if flags != PROVIDER_COMPILE_FLAGS
      raise "Zlib provider zlibCompileFlags() mismatch: expected 0x#{PROVIDER_COMPILE_FLAGS.to_s(16)}, got 0x#{flags.to_s(16)}"
    end

    {
      path: resolved.freeze,
      sha256: actual_sha.freeze,
      zlib_version: version.freeze,
      compile_flags: flags,
    }.freeze
  end
end
