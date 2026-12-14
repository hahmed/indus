require "json"
require "digest"
require "fileutils"
require "open3"
require "rbconfig"
require_relative "provider"

module HMACPreparation
  ROOT = __dir__
  PINS = {
    "ossl_hmac.c" => "7e041dd1a3a82fec662b05269df61ad3d8bb8cd7509ee67b48e3bbf53a2f52dc",
    "reference/ossl_digest.c" => "864f866d002ae9db188dd79b68fd5f056217f1413ae093b8c16005b84e271489",
    "reference/ossl.c" => "b5f8221411cedc8ee0a3518ddd2c8f7406a0f07a9550bacacb91acb52fe6b306",
    "reference/ossl.h" => "d495edb258e9341d85ef302d6e05bb5cbb99e1fae4d404810be71d2a077fb5db",
    "lib/openssl/hmac.rb" => "c83bf325f9dc446ea0d24daa6bd43ed5150a928b4527c7d112d5173a9b88209c",
    "COPYING" => "f5eb1b2956d5f7a67b2e5722a3749bc2fe86f9c580f2e3f5a08519cf073b5864",
    "BSDL" => "a5e3042dacb53eebda91f3b1caefbfec8307711df8c4ed1ed20e4e97c43307a4",
  }.freeze

  def self.environment
    HMACProvider.environment_guard
    {
      executable: RbConfig.ruby,
      description: RUBY_DESCRIPTION,
      gem_path: Gem.path,
      json: JSON::VERSION,
    }
  end

  def self.inputs
    files = Dir[File.join(ROOT, "**/*")].select do |p|
      File.file?(p) && (%w[.rb .c .h .json].include?(File.extname(p)) || %w[COPYING BSDL].include?(File.basename(p)))
    end
    files += Dir[File.expand_path("../../../lib/**/*.{rb,s}", ROOT)]
    files.sort.to_h { [_1, Digest::SHA256.file(_1).hexdigest] }
  end

  def self.prepare(dir, provider_file: nil, crypto: nil, include_dir: nil)
    environment
    provider =
      if provider_file
        HMACProvider.load(File.expand_path(provider_file))
      else
        raise "provider_file or explicit crypto + include_dir required" unless crypto && include_dir
        HMACProvider.capture(crypto, include_dir)
      end
    crypto_path, inc_dir = provider.values_at("library", "include")
    raise "output inside source tree unsupported" if dir.start_with?(ROOT + "/")
    raise "fresh output required" if File.exist?(dir)
    PINS.each do |file, sha|
      raise "original source pin changed #{file}" unless Digest::SHA256.file(File.join(ROOT, "vendor", file)).hexdigest == sha
    end
    raise "arm64 Darwin LP64 only" unless RUBY_PLATFORM.include?("arm64-darwin") && [0].pack("J").bytesize == 8
    inventory = JSON.parse(File.read(File.join(ROOT, "upstream.json")))
    records = inventory.fetch("immutable_source_pins")
    raise "upstream inventory selection" unless records.size == 5 &&
      records.values.map { _1.fetch("path") }.sort == PINS.keys.reject { %w[COPYING BSDL].include?(_1) }.sort
    span_count = 0
    inventory.fetch("helper_and_header_spans").each do |file, spans|
      record = records.fetch(file)
      path = record.fetch("path")
      source = File.binread(File.join(ROOT, "vendor", path))
      raise "upstream pin inventory changed" unless record.fetch("sha256") == PINS.fetch(path) && record.fetch("bytes") == source.bytesize
      spans.each_value do |span|
        first, last = span.fetch("lines")
        text = source.lines[(first - 1)..(last - 1)].join
        raise "upstream span inventory changed" unless Digest::SHA256.hexdigest(text) == span.fetch("sha256")
        span_count += 1
      end
    end
    raise "upstream span count changed" unless span_count == 19
    FileUtils.mkdir_p(dir)
    digest = File.binread(File.join(ROOT, "vendor/reference/ossl_digest.c"))
    common = File.binread(File.join(ROOT, "vendor/reference/ossl.c"))
    spans = []
    select = lambda do |name, source, first, last|
      a = source.index(first) or raise "missing start #{name}"
      b = source.index(last, a + first.bytesize) or raise "missing end #{name}"
      text = source.byteslice(a...b)
      spans << {
        name: name, start_byte: a, end_byte: b, first_line: source.byteslice(0, a).count("\n") + 1,
        sha256: Digest::SHA256.hexdigest(text), bytes: text.bytesize,
      }
      text
    end
    prefix = select.call("digest prelude + original ossl_evp_md_fetch", digest, "/*", "\nVALUE\nossl_digest_new")
    hex = select.call("original ossl_bin2hex", common, "void\nossl_bin2hex(", "\n/*")
    errors = select.call("original entire error helper closure", common, "static ID id_i_errors;", "\n/*\n * call-seq:")
    helpers = prefix + "\n" + hex + "\n" + errors + <<~C

      /* OWNED component environment seeding, NOT original Digest/openssl Init. */
      void hc_seed_helpers(VALUE digest,VALUE error,ID errors_id) {
          cDigest=digest; eDigestError=error; id_i_errors=errors_id;
      }
    C
    helpers_path = File.join(dir, "helpers.c")
    File.binwrite(helpers_path, helpers)
    File.write(File.join(dir, "source-spans.json"), JSON.pretty_generate(spans))
    library = File.join(dir, "hmac-component.dylib")
    args = [
      "clang", "-dynamiclib", "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror",
      "-Wno-unused-function", "-Wno-unused-variable", "-Wno-missing-field-initializers", "-Wno-deprecated-declarations",
      "-I", File.join(ROOT, "include"), "-I", inc_dir,
      File.join(ROOT, "vendor/ossl_hmac.c"), helpers_path, File.join(ROOT, "component.c"),
      crypto_path, "-o", library,
    ]
    pp_out, pp_err, pp_status = Open3.capture3(
      "timeout", "-k", "2", "15", "clang", "-dM", "-E",
      "-I", File.join(ROOT, "include"), "-I", inc_dir, "-x", "c", "-include", "ossl.h", "/dev/null"
    )
    raise "target preprocessor failed #{pp_err}" unless pp_status.success?
    File.write(File.join(dir, "target-macros.txt"), pp_out)
    stdout, stderr, status = Open3.capture3("timeout", "-k", "2", "40", *args)
    File.write(File.join(dir, "build.json"), JSON.pretty_generate({
      command: args, stdout: stdout, stderr: stderr, status: status.exitstatus, signal: status.termsig,
    }))
    raise "original HMAC component build failed: #{stderr}" unless status.success?
    HMACProvider.admit_runtime(provider, library)
    provider_path = File.join(dir, "provider.json")
    inventory_path = File.join(dir, "init-inventory.json")
    File.write(provider_path, JSON.pretty_generate(provider))
    inv_out, inv_err, inv_status = Open3.capture3(
      "timeout", "-k", "2", "20", RbConfig.ruby, File.join(ROOT, "inventory.rb"), library, provider_path, inventory_path
    )
    File.write(File.join(dir, "inventory.stdout"), inv_out)
    File.write(File.join(dir, "inventory.stderr"), inv_err)
    raise "actual Init inventory failed #{inv_err}" unless inv_status.success?
    manifest = {
      provider: provider,
      role: "original_full_ossl_hmac_C_and_Init_NATIVE_COMPONENT_ONLY",
      abi_version: 2,
      inputs: inputs,
      pins: PINS,
      helper_spans: spans,
      library: library,
      environment: environment,
      macros: { OSSL_USE_PROVIDER: 1, HAVE_ERR_GET_ERROR_ALL: 1, PRIsVALUE: "private V formatter", Qnil: 0 },
      crypto: crypto_path,
      crypto_sha256: Digest::SHA256.file(crypto_path).hexdigest,
      target_macro_definitions: pp_out.lines.grep(/\A#define (OSSL_USE_PROVIDER|HAVE_ERR_GET_ERROR_ALL|EVP_MAX_MD_SIZE|EVP_PKEY_HMAC|RUBY_TYPED_FREE_IMMEDIATELY|RUBY_TYPED_WB_PROTECTED|PRIsVALUE|Qnil) /),
      artifacts: [
        library, helpers_path, File.join(dir, "source-spans.json"),
        File.join(dir, "target-macros.txt"), provider_path, inventory_path,
      ].to_h { [_1, Digest::SHA256.file(_1).hexdigest] },
      unsupported: %w[whole_openssl_require managed_callbacks provider_holders Digest_instances to_str debug_warnings],
      ownership: "one native arena under Registry root cleanup + precise GC mark/sweep + call-scoped scratch",
    }
    File.write(File.join(dir, "component.json"), JSON.pretty_generate(manifest))
  end
end

if $PROGRAM_NAME == __FILE__
  HMACPreparation.prepare(
    File.expand_path(ARGV.fetch(0)),
    provider_file: ARGV[1],
    crypto: ENV["INDUS_LIBCRYPTO"],
    include_dir: ENV["INDUS_OPENSSL_INCLUDE"]
  )
end
