require "minitest/autorun"
require "tmpdir"
require "rbconfig"
require "fileutils"
require "json"
require "open3"
require_relative "../../lib/indus"
require_relative "../../experiments/semantic-import/zlib-init/profile"
require_relative "../../experiments/semantic-import/zlib-init/prepare"
require_relative "../../experiments/semantic-import/zlib-init/component"

class ZlibComponentTest < Minitest::Test
  def setup
    @work = Dir.mktmpdir("indus-zlib-init")
    @headers = RbConfig::CONFIG.fetch("rubyhdrdir")
    @profile = ZlibProfile.run(File.join(@work, "profile"), @headers)
    @prepared = File.join(@work, "prepared")
    ZlibPrepare.run(@profile, @prepared)
  end

  def teardown
    FileUtils.rm_rf(@work)
  end

  def test_full_177_effect_inventory_matches_cruby_3_2_3
    profile = JSON.parse(File.read(@profile))
    init = profile.fetch("init_effects")
    ledger = init.fetch("ledger")
    assert_equal 177, ledger.fetch("total_active_calls")
    assert_equal 38, ledger.fetch("scalar_constants")
    assert_equal 15, ledger.fetch("direct_zlib_classes")
    assert_equal 53, ledger.fetch("zlib_constants_total")
    assert_equal 4, ledger.fetch("gzipfile_classes")
    assert_equal 19, ledger.fetch("total_classes")
    assert_equal 57, ledger.fetch("total_constants_all_namespaces")
    assert_equal 6, ledger.fetch("module_functions")
    assert_equal 10, ledger.fetch("singleton_methods")
    assert_equal 83, ledger.fetch("instance_methods")

    cruby_json = cruby_output(<<~RUBY)
      require "zlib"
      require "json"
      scalars = Zlib.constants(false).sort.filter_map do |c|
        v = Zlib.const_get(c)
        [c.to_s, v] unless v.is_a?(Class)
      end.to_h
      classes = (
        Zlib.constants(false).map { Zlib.const_get(_1) } +
        Zlib::GzipFile.constants(false).map { Zlib::GzipFile.const_get(_1) }
      ).select { _1.is_a?(Class) }.uniq.sort_by(&:name).to_h do |k|
        [k.name, {
          superclass: k.superclass.name,
          public_instance: k.public_instance_methods(false).sort.to_h { [_1.to_s, k.instance_method(_1).arity] },
          private_instance: k.private_instance_methods(false).sort.to_h { [_1.to_s, k.instance_method(_1).arity] },
          singleton: (k.singleton_methods(false) - k.superclass.singleton_methods(false)).sort.to_h { [_1.to_s, k.method(_1).arity] },
        }]
      end
      puts JSON.generate({
        scalars: scalars,
        module_functions: Zlib.private_instance_methods(false).sort.to_h { [_1.to_s, Zlib.instance_method(_1).arity] },
        zlib_singletons: (Zlib.singleton_methods(false) - Zlib.private_instance_methods(false)).sort.to_h { [_1.to_s, Zlib.method(_1).arity] },
        classes: classes,
      })
    RUBY
    oracle = JSON.parse(cruby_json)

    extracted_scalars = init.fetch("scalar_constants").to_h { |c| [c.fetch("name"), c.fetch("value")] }
    assert_equal oracle.fetch("scalars"), extracted_scalars

    extracted_mf = init.fetch("module_functions").to_h { |m| [m.fetch("name"), m.fetch("arity")] }
    assert_equal oracle.fetch("module_functions"), extracted_mf

    extracted_zsing = init.fetch("singleton_methods").select { |m| m.fetch("owner") == "Zlib" }.to_h { |m| [m.fetch("name"), m.fetch("arity")] }
    assert_equal oracle.fetch("zlib_singletons"), extracted_zsing

    extracted_classes = init.fetch("classes").to_h { |c| [c.fetch("full_name"), c.fetch("superclass")] }
    assert_equal oracle.fetch("classes").transform_values { |v| v.fetch("superclass") }, extracted_classes

    init.fetch("classes").each do |klass|
      name = klass.fetch("full_name")
      expected = oracle.fetch("classes").fetch(name)
      pub = init.fetch("instance_methods").select { |m| m.fetch("owner") == name && m.fetch("visibility") == "public" }.to_h { |m| [m.fetch("name"), m.fetch("arity")] }
      priv = init.fetch("instance_methods").select { |m| m.fetch("owner") == name && m.fetch("visibility") == "private" }.to_h { |m| [m.fetch("name"), m.fetch("arity")] }
      sing = init.fetch("singleton_methods").select { |m| m.fetch("owner") == name }.to_h { |m| [m.fetch("name"), m.fetch("arity")] }
      assert_equal expected.fetch("public_instance"), pub, "public instance methods mismatch for #{name}"
      assert_equal expected.fetch("private_instance"), priv, "private instance methods mismatch for #{name}"
      assert_equal expected.fetch("singleton"), sing, "singleton methods mismatch for #{name}"
    end
  end

  def test_require_idempotency_constants_and_error_hierarchy_match_cruby_on_both_heaps
    program = <<~RUBY
      require "zlib"
      require "zlib"
      require "zlib.so"
      puts Zlib::VERSION
      puts Zlib::VERSION.frozen?
      puts Zlib::ZLIB_VERSION
      puts Zlib::ZLIB_VERSION.frozen?
      puts Zlib::DEFAULT_COMPRESSION
      puts Zlib::MAX_WBITS
      puts Zlib::FINISH
      puts Zlib::OS_UNIX

      begin
        raise Zlib::DataError, "bad stream"
      rescue Zlib::Error => e
        puts "RESCUED_DATA:\#{e.message}"
      end

      begin
        raise Zlib::GzipFile::CRCError, "bad crc"
      rescue Zlib::GzipFile::Error => e
        puts "RESCUED_GZIP:\#{e.message}"
      end
      0
    RUBY

    registry = fresh_registry
    expanded = Indus.expand_requires(program, @work, {}, native: registry)
    assert_equal 1, expanded.scan("module Zlib").size
    assert_equal 2, expanded.scan(/^false$/).size

    expected = cruby_output(program)
    assert_equal expected, run_indus(program, heap_mb: nil)
    assert_equal expected, run_indus(program, heap_mb: 2)
  end

  def test_unadmitted_methods_and_stream_allocators_explicitly_refuse
    [
      ["Zlib.crc32", "require 'zlib'\nZlib.crc32('abc')\n"],
      ["Zlib.adler32", "require 'zlib'\nZlib.adler32('abc')\n"],
      ["Zlib.zlib_version", "require 'zlib'\nZlib.zlib_version\n"],
      ["Zlib.deflate", "require 'zlib'\nZlib.deflate('abc')\n"],
      ["Zlib.inflate", "require 'zlib'\nZlib.inflate('abc')\n"],
      ["Zlib.gzip", "require 'zlib'\nZlib.gzip('abc')\n"],
      ["Zlib.gunzip", "require 'zlib'\nZlib.gunzip('abc')\n"],
      ["Zlib::Deflate.deflate", "require 'zlib'\nZlib::Deflate.deflate('abc')\n"],
      ["Zlib::Inflate.inflate", "require 'zlib'\nZlib::Inflate.inflate('abc')\n"],
      ["Zlib::GzipFile.wrap", "require 'zlib'\nZlib::GzipFile.wrap(nil)\n"],
      ["Zlib::ZStream.new", "require 'zlib'\nZlib::ZStream.new\n"],
      ["Zlib::Deflate.new", "require 'zlib'\nZlib::Deflate.new\n"],
      ["Zlib::Inflate.new", "require 'zlib'\nZlib::Inflate.new\n"],
      ["Zlib::GzipFile.new", "require 'zlib'\nZlib::GzipFile.new\n"],
      ["Zlib::GzipWriter.new", "require 'zlib'\nZlib::GzipWriter.new(nil)\n"],
      ["Zlib::GzipReader.new", "require 'zlib'\nZlib::GzipReader.new(nil)\n"],
      ["Zlib::GzipFile::Error#input", "require 'zlib'\nZlib::GzipFile::Error.new.input\n"],
    ].each do |label, source|
      error = assert_raises(StandardError, "expected refusal for #{label}") do
        Indus.compile(source, native: fresh_registry)
      end
      assert(
        error.message.include?("unsupported native operation: #{label}") ||
          error.message.include?("native allocation unavailable or lifetime unproved"),
        "unexpected refusal message for #{label}: #{error.message}"
      )
    end
  end

  def test_allocator_level_refusal_survives_subclass_override_constant_path_and_bare_new
    [
      ["ZStream subclass override initialize", <<~RUBY],
        require "zlib"
        class CustomZStream < Zlib::ZStream
          def initialize
          end
        end
        CustomZStream.new
      RUBY
      ["GzipFile subclass override initialize + bare new", <<~RUBY],
        require "zlib"
        class CustomGzipFile < Zlib::GzipFile
          def initialize
          end
          def self.make
            new
          end
        end
        CustomGzipFile.make
      RUBY
      ["Deflate subclass override initialize", <<~RUBY],
        require "zlib"
        class CustomDeflate < Zlib::Deflate
          def initialize
          end
        end
        CustomDeflate.new
      RUBY
      ["GzipReader subclass override initialize", <<~RUBY],
        require "zlib"
        class CustomGzipReader < Zlib::GzipReader
          def initialize
          end
        end
        CustomGzipReader.new
      RUBY
      ["top-level constant path ::Zlib::ZStream.new", <<~RUBY],
        require "zlib"
        ::Zlib::ZStream.new
      RUBY
      ["top-level constant path ::Zlib::GzipFile.new", <<~RUBY],
        require "zlib"
        ::Zlib::GzipFile.new
      RUBY
      ["ZStream.allocate", <<~RUBY],
        require "zlib"
        Zlib::ZStream.allocate
      RUBY
      ["Deflate.allocate", <<~RUBY],
        require "zlib"
        Zlib::Deflate.allocate
      RUBY
      ["GzipReader reflection refused", <<~RUBY],
        require "zlib"
        Zlib::GzipReader.instance_methods(false)
      RUBY
    ].each do |label, source|
      error = assert_raises(StandardError, "expected allocator/reflection refusal for #{label}") do
        Indus.compile(source, native: fresh_registry)
      end
      assert(
        error.message.include?("native allocation unavailable or lifetime unproved") ||
          error.message.include?("native method reflection unsupported") ||
          error.message.include?("unsupported native operation") ||
          error.message.include?("allocate"),
        "unexpected refusal message for #{label}: #{error.message}"
      )
    end
  end

  def test_without_zlib_component_require_zlib_refuses
    assert_raises(Indus::RequireError) do
      Indus.compile("require 'zlib'\n", native: Indus::Native::Registry.new)
    end
  end

  def test_sdk_1_2_12_header_fallback_is_refused
    sdk_include = "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/usr/include"
    if File.file?(File.join(sdk_include, "zlib.h"))
      assert_raises(RuntimeError) do
        ZlibSourcePins.verify_header(sdk_include)
      end
    end
  end

  def test_sealed_manifest_refuses_tampered_artifacts
    tamper_and_check("zlib.rb") { |p| File.write(p, File.read(p) + "\n# tampered\n") }
    tamper_and_check("manifest.json") do |p|
      data = JSON.parse(File.read(p))
      data["role"] = "tampered_role"
      File.write(p, JSON.pretty_generate(data))
    end
    tamper_and_check("manifest.json") do |p|
      data = JSON.parse(File.read(p))
      data["provider"]["sha256"] = "0" * 64
      File.write(p, JSON.pretty_generate(data))
    end
    tamper_and_check("manifest.json") do |p|
      data = JSON.parse(File.read(p))
      bad_profile = File.join(File.dirname(p), "bad-profile.json")
      File.write(bad_profile, File.read(@profile) + "\n")
      data["profile_path"] = bad_profile
      File.write(p, JSON.pretty_generate(data))
    end
  end

  private
    def fresh_registry
      registry = Indus::Native::Registry.new
      ZlibInitComponent.install(registry, prepared: @prepared)
      registry
    end

    def cruby_output(program)
      stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", program)
      assert status.success?, "CRuby failed: #{stderr}"
      stdout
    end

    def run_indus(program, heap_mb:)
      registry = fresh_registry
      unit = Indus.compile(program, native: registry)
      output_file = File.join(@work, "indus-#{heap_mb || 'plain'}-#{rand(1_000_000)}.stdout")
      previous_heap = ENV["INDUS_HEAP_MB"]
      if heap_mb
        ENV["INDUS_HEAP_MB"] = heap_mb.to_s
      else
        ENV.delete("INDUS_HEAP_MB")
      end

      STDOUT.flush
      saved = STDOUT.dup
      status = nil
      begin
        STDOUT.reopen(output_file, "w")
        status = Indus::Metal.run(unit)
        STDOUT.flush
      ensure
        STDOUT.reopen(saved)
        saved.close
        if previous_heap.nil?
          ENV.delete("INDUS_HEAP_MB")
        else
          ENV["INDUS_HEAP_MB"] = previous_heap
        end
      end

      assert_equal 0, status, "Indus::Metal.run returned #{status}"
      File.binread(output_file)
    end

    def tamper_and_check(filename)
      copy = File.join(@work, "tamper-#{filename}-#{rand(1_000_000)}")
      FileUtils.cp_r(@prepared, copy)
      yield File.join(copy, filename)
      assert_raises(RuntimeError) do
        ZlibInitComponent.install(Indus::Native::Registry.new, prepared: copy)
      end
    end
end
