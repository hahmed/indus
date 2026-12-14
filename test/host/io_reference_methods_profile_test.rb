require "minitest/autorun"
require "json"
require "tmpdir"
require_relative "../../lib/indus"
require_relative "../../experiments/openssl-boundary/bootstrap/run"

class IOReferenceMethodsProfileTest < Minitest::Test
  def test_io_reference_methods_fold_guard_without_admitting_io_allocation_or_execution
    registry = Indus::Native::Registry.new
    registry.imported_class(:IO)
    registry.reference_instance_methods(:IO, names: %i[timeout timeout=], own: %i[wait_writable])
    assert_equal({ IO: %i[timeout timeout=] }, registry.reference_methods)
    assert_equal({ IO: %i[wait_writable] }, registry.reference_own_methods)
    assert_raises(Indus::Native::Error) { registry.reference_instance_methods(:File, names: [:read]) }

    folded = <<~RUBY
      class IO; end
      unless IO.method_defined?(:wait_writable, false)
        raise "false own-method branch should be folded dead"
      end
      module Forwarder
        if IO.method_defined?(:timeout)
          def has_timeout_wrapper
            42
          end
        end
      end
      class Box
        include Forwarder
      end
      raise "guard did not fold" unless Box.new.has_timeout_wrapper == 42
      0
    RUBY
    assert_equal 0, Indus::Metal.run(Indus.compile(folded, native: registry))

    # Imported :IO with nil allocator MUST refuse allocation/execution at compile time
    # rather than fabricating an empty Ruby IO instance or catchable NoMethodError.
    ["class IO; end; IO.new", "class IO; end; IO.new.timeout"].each do |snippet|
      call_reg = Indus::Native::Registry.new
      call_reg.imported_class(:IO)
      call_reg.reference_instance_methods(:IO, names: %i[timeout timeout=])
      err = assert_raises(Indus::Native::Error, snippet) { Indus.compile(snippet, native: call_reg) }
      assert_includes err.message, "native allocation unavailable"
    end
  end

  def test_bootstrap_profile_rejects_legacy_version_missing_io_methods_and_ambient_provider
    Dir.mktmpdir("indus-io-profile") do |dir|
      base_profile = {
        "ruby" => "4.0.9",
        "openssl_gem" => "4.0.0",
        "platform" => RUBY_PLATFORM,
        "io_wait" => {
          "gem" => "0.4.0",
          "declarations_unchanged" => true,
          "requires" => [true, false, false, false],
        },
        "string_methods" => ["bytesize"],
      }

      # 1. Missing profile_version (legacy v1) -> refused.
      legacy = File.join(dir, "legacy.json")
      File.write(legacy, JSON.generate(base_profile))
      with_env("INDUS_OPENSSL_PROFILE" => legacy, "INDUS_LIBCRYPTO" => nil, "INDUS_LIBSSL" => nil) do
        err = assert_raises(RuntimeError) { OpenSSLBootstrap.run(arguments: ["openssl"]) }
        assert_includes err.message, "unsupported reference profile version"
      end

      # 2. Wrong profile_version -> refused.
      wrong_ver = File.join(dir, "v1.json")
      File.write(wrong_ver, JSON.generate(base_profile.merge("profile_version" => 1)))
      with_env("INDUS_OPENSSL_PROFILE" => wrong_ver, "INDUS_LIBCRYPTO" => nil, "INDUS_LIBSSL" => nil) do
        err = assert_raises(RuntimeError) { OpenSSLBootstrap.run(arguments: ["openssl"]) }
        assert_includes err.message, "unsupported reference profile version"
      end

      # 3. Missing io_methods in profile_version 2 -> refused.
      no_io = File.join(dir, "no_io.json")
      File.write(no_io, JSON.generate(base_profile.merge("profile_version" => 2)))
      with_env("INDUS_OPENSSL_PROFILE" => no_io, "INDUS_LIBCRYPTO" => nil, "INDUS_LIBSSL" => nil) do
        err = assert_raises(KeyError) { OpenSSLBootstrap.run(arguments: ["openssl"]) }
        assert_includes err.message, "io_methods"
      end

      # 4. Valid profile_version 2 without INDUS_LIBCRYPTO -> refused (no ambient provider fallback).
      valid = File.join(dir, "v2.json")
      File.write(valid, JSON.generate(base_profile.merge("profile_version" => 2, "io_methods" => ["timeout"], "io_own_methods" => ["wait_writable"])))
      with_env("INDUS_OPENSSL_PROFILE" => valid, "INDUS_LIBCRYPTO" => nil, "INDUS_LIBSSL" => nil) do
        err = assert_raises(KeyError) { OpenSSLBootstrap.run(arguments: ["openssl"]) }
        assert_includes err.message, "INDUS_LIBCRYPTO"
      end
    end
  end

  private
  def with_env(overrides)
    saved = overrides.keys.to_h { [_1, ENV[_1]] }
    overrides.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
    yield
  ensure
    saved.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end
end
