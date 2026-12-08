require "minitest/autorun"
require "tmpdir"
require_relative "../../lib/indus"

class NativeFeatureTest < Minitest::Test
  def test_registered_adapter_and_relative_helper_compile_without_host_execution
    Dir.mktmpdir("indus-feature") do |dir|
      adapter = File.join(dir, "adapter.rb")
      File.write(File.join(dir, "helper.rb"), "def feature_argument = -42\n")
      File.write(adapter, <<~RUBY)
        require_relative "helper"
        module NativeFeatureProof
          VALUE = __native_call(:abs, feature_argument)
        end
      RUBY
      library = Indus::Native::Library.new(RUBY_PLATFORM.include?("darwin") ? "/usr/lib/libSystem.B.dylib" : "libc.so.6")
      bindings = Indus::Native::Registry.new
      bindings.bind(:abs, library: library, symbol: "abs", arguments: [:int32], result: :int32)
      bindings.feature("feature.so", path: adapter)
      # Registration snapshots the adapter. It does not execute it as host Ruby.
      File.write(adapter, 'raise "changed after registration"')
      unit = Indus.compile(<<~RUBY, native: bindings)
        require "feature.so"
        require "feature.so"
        raise "native adapter did not run" unless NativeFeatureProof::VALUE == 42
        0
      RUBY
      assert_equal 0, Indus::Metal.run(unit)
    end
  end

  def test_canonical_identity_metadata_and_require_relative_are_preserved
    Dir.mktmpdir("indus-feature") do |dir|
      adapter = File.join(dir, "adapter.rb")
      File.write(adapter, "puts __FILE__\nputs __dir__\nputs __LINE__\n")
      File.symlink(adapter, File.join(dir, "alias.rb"))
      bindings = Indus::Native::Registry.new
      bindings.feature("feature.so", path: File.join(dir, "alias.rb"))
      expanded = Indus.expand_requires("require 'feature.so'\nrequire_relative 'adapter'", dir, {}, native: bindings)
      assert_equal 1, expanded.scan(File.realpath(adapter).dump).size
      assert_includes expanded, File.realpath(dir).dump
      assert_includes expanded, "puts 3"
      assert_includes expanded, "false"
      assert_raises(Indus::RequireError) do
        Indus.expand_requires("require_relative 'feature.so'", dir, {}, native: bindings)
      end
    end
  end

  def test_nested_features_and_aliases_share_the_registry_and_identity
    Dir.mktmpdir("indus-feature") do |dir|
      outer = File.join(dir, "outer.rb")
      inner = File.join(dir, "inner.rb")
      File.write(outer, "require 'inner.so'\nputs 111\n")
      File.write(inner, "puts 222\n")
      bindings = Indus::Native::Registry.new
      bindings.feature("outer.so", path: outer)
      bindings.feature("inner.so", path: inner)
      bindings.feature("alias.so", path: inner)
      expanded = Indus.expand_requires("require 'outer.so'\nrequire 'alias.so'", dir, {}, native: bindings)
      assert_equal 1, expanded.scan("puts 111").size
      assert_equal 1, expanded.scan("puts 222").size
      assert_operator expanded.index("puts 222"), :<, expanded.index("puts 111")
    end
  end

  def test_unknown_features_and_adapter_dependencies_refuse
    Dir.mktmpdir("indus-feature") do |dir|
      adapter = File.join(dir, "adapter.rb")
      File.write(adapter, "require 'unregistered_nested.so'\n")
      bindings = Indus::Native::Registry.new
      bindings.feature("feature.so", path: adapter)
      error = assert_raises(Indus::RequireError) { Indus.compile("require 'feature.so'", native: bindings) }
      assert_includes error.message, "adapter.rb"
      assert_includes error.message, "unregistered_nested.so"
      assert_raises(Indus::RequireError) { Indus.compile("require 'feature.so'") }
    end
  end

  def test_registration_validation_and_sealing
    Dir.mktmpdir("indus-feature") do |dir|
      path = File.join(dir, "adapter.rb")
      File.write(path, "42")
      bindings = Indus::Native::Registry.new
      [nil, :feature, "feature", "../feature.so", "/feature.so", "feature.so\0"].each do |name|
        assert_raises(Indus::Native::Error) { bindings.feature(name, path: path) }
      end
      bindings.feature("feature.so", path: path)
      assert_raises(Indus::Native::Error) { bindings.feature("feature.so", path: path) }
      assert_raises(Indus::Native::Error) { bindings.feature("missing.so", path: "#{dir}/missing") }
      assert bindings.find_feature("feature.so").frozen?
      assert bindings.find_feature("feature.so").source.frozen?
      bindings.seal
      assert_raises(Indus::Native::Error) { bindings.feature("second.so", path: path) }
    end
  end
end
