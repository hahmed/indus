require "minitest/autorun"
require "tmpdir"
require "open3"
require_relative "../../lib/indus"

class NativeBootstrapBoundariesTest < Minitest::Test
  def test_explicit_extensionless_alias_shares_the_snapshot_and_require_identity
    Dir.mktmpdir("indus-feature-alias") do |directory|
      path = File.join(directory, "adapter.rb")
      File.write(path, "module AliasVendor; VALUE = 42; end")
      registry = Indus::Native::Registry.new
      registry.feature("vendor.so", path: path)
      name = +"vendor"
      registry.feature_alias(name, of: "vendor.so")
      name.replace("changed")
      assert_same registry.find_feature("vendor.so"), registry.find_feature("vendor")
      source = Indus.expand_requires("require 'vendor'; require 'vendor.so'", directory, {}, native: registry)
      assert_equal 1, source.scan("VALUE = 42").size
      assert_raises(Indus::Native::Error) { registry.feature_alias("vendor", of: "vendor.so") }
      assert_raises(Indus::Native::Error) { registry.feature_alias("../vendor", of: "vendor.so") }
      assert_raises(Indus::Native::Error) { registry.feature_alias("missing", of: "missing.so") }
      registry.seal
      assert_raises(Indus::Native::Error) { registry.feature_alias("another", of: "vendor.so") }
    end
  end

  def test_a_known_namespace_guard_loads_at_its_original_position
    Dir.mktmpdir("indus-guarded-load") do |directory|
      path = File.join(directory, "helper.rb")
      File.write(path, 'raise "load order" unless BOOT_ORDER.length == 1; BOOT_ORDER << 2')
      source = <<~RUBY
        module GuardedVendor; end
        BOOT_ORDER = []
        BOOT_ORDER << 1
        if defined?(GuardedVendor)
          require #{path.dump}
        end
        BOOT_ORDER << 3
        raise 'order' unless BOOT_ORDER == [1, 2, 3]
        0
      RUBY
      assert_equal 0, Indus::Metal.run(Indus.compile(source, native: Indus::Native::Registry.new))
    end
  end

  def test_mutable_regex_dependencies_are_not_snapshotted_across_effects
    [
      'TEXT = "a"; TEXT << "b"; PATTERN = /#{TEXT}/',
      'TEXT = "a"; copy = TEXT; copy << "b"; PATTERN = /#{TEXT}/',
    ].each do |source|
      error = assert_raises(RuntimeError) { Indus.compile(source) }
      assert_includes error.message, "potentially mutating initializer"
    end
  end

  def test_nonblock_dependency_loads_once_without_claiming_descriptor_operations
    registry = Indus::Native::Registry.new
    path = File.expand_path('../../experiments/openssl-boundary/bootstrap/nonblock.rb', __dir__)
    registry.feature('io/nonblock.so', path: path)
    registry.feature_alias('io/nonblock', of: 'io/nonblock.so')
    source = "require 'io/nonblock'; require 'io/nonblock.so'; 0"
    expanded = Indus.expand_requires(source, __dir__, {}, native: registry)
    assert_equal 1, expanded.scan('def nonblock?').size
    assert_equal 0, Indus::Metal.run(Indus.compile(source, native: registry))
  end

  def test_empty_wait_feature_preserves_conditional_require_identity_against_cruby
    registry = lambda do
      Indus::Native::Registry.new.tap do |native|
        path = File.expand_path('../../experiments/openssl-boundary/bootstrap/wait.rb', __dir__)
        native.feature('io/wait.so', path: path)
        native.feature_alias('io/wait', of: 'io/wait.so')
      end
    end
    [false, true].each do |enabled|
      source = <<~RUBY
        def load_wait(enabled)
          if enabled
            require 'io/wait'
          else
            false
          end
        end
        puts load_wait(#{enabled})
        puts require('io/wait.so')
        puts require('io/wait')
        puts load_wait(true)
      RUBY
      want, errors, status = Open3.capture3(RbConfig.ruby, '-e', source)
      assert status.success?, errors
      assert_equal want, run_stdout(source, registry.call)
    end
    path = registry.call.find_feature('io/wait').path
    assert_empty Prism.parse(File.read(path)).value.statements.body
    assert_raises(Indus::Native::Error) { registry.call.feature_alias('io/wait.bundle', of: 'io/wait.so') }
    assert_raises(Indus::RequireError) do
      Indus.compile("$__indus_empty_feature_0 = true; require 'io/wait'", native: registry.call)
    end
  end

  def test_empty_adapter_expansion_never_moves_nonempty_initialization_or_declarations
    Dir.mktmpdir('indus-nonempty-feature') do |directory|
      ['ORDER << 1', 'class EffectfulFeature; end', 'nil'].each do |body|
        path = File.join(directory, 'effect.rb')
        File.write(path, body)
        registry = Indus::Native::Registry.new
        registry.feature('effect.so', path: path)
        expanded = Indus.expand_requires("if true; require 'effect.so'; end", directory, {}, native: registry)
        assert_includes expanded, "require 'effect.so'"
        assert_raises(Indus::RequireError) { Indus.compile(expanded, native: registry) }
      end
    end
  end

  def test_frozen_prefix_negation_keeps_only_the_actual_branch
    registry = -> { Indus::Native::Registry.new.tap { _1.reference_instance_methods(:String, names: []) } }
    %w[OpenSSL LibreSSL].each do |provider|
      source = <<~RUBY
        VERSION = #{"#{provider} reference".dump}.freeze
        if !VERSION.start_with?("OpenSSL")
          puts "compatibility"
        else
          puts "standard"
        end
      RUBY
      want, errors, status = Open3.capture3(RbConfig.ruby, '-e', source)
      assert status.success?, errors
      assert_equal want, run_stdout(source, registry.call)
    end
    source = 'VERSION = "OpenSSL reference".freeze; if !VERSION.start_with?("OpenSSL"); __native_unavailable("dead branch"); end; puts "loaded"'
    assert_equal "loaded\n", run_stdout(source, registry.call)
  end

  def test_prefix_negation_never_ignores_reopened_core_dispatch
    registry = -> { Indus::Native::Registry.new.tap { _1.reference_instance_methods(:String, names: []) } }
    [
      'class String; def start_with?(prefix); false; end; end',
      'class TrueClass; def !; true; end; end',
      'class FalseClass; def !; false; end; end',
    ].each do |override|
      source = override + '; VERSION = "OpenSSL reference".freeze; puts !VERSION.start_with?("OpenSSL")'
      error = assert_raises(RuntimeError) { Indus.compile(source, native: registry.call) }
      assert_includes error.message, 'core metaprogramming classes'
    end
  end

  def test_repeated_literal_array_join_freeze_is_a_value_proof_not_a_namespace_proof
    registry = -> do
      Indus::Native::Registry.new.tap { _1.reference_instance_methods(:String, names: []) }
    end
    source = 'FORMAT = (["%.4x"] * 8).join(":").freeze; puts FORMAT'
    want, errors, status = Open3.capture3(RbConfig.ruby, '-e', source)
    assert status.success?, errors
    assert_equal want, run_stdout(source, registry.call)
    namespace = 'class FreezeNamespace; end; def choose; FreezeNamespace; end; choose.freeze'
    error = assert_raises(Indus::RequireError) { Indus.compile(namespace, native: registry.call) }
    assert_includes error.message, 'cannot prove freezing a value rather than a namespace'
    mutation = 'class Array; def join(separator); FreezeNamespace; end; end; ' + namespace + '; ' + source
    error = assert_raises(RuntimeError) { Indus.compile(mutation, native: registry.call) }
    assert_includes error.message, 'core metaprogramming classes: Array'
  end

  def test_native_named_singleton_visibility_loads_but_calls_refuse
    source = <<~RUBY
      class VisibilityVendor
        def self.internal; 42; end
        class << self
          private :internal
        end
      end
    RUBY
    registry = -> { Indus::Native::Registry.new.tap { _1.imported_class(:VisibilityVendor) } }
    assert_equal 0, Indus::Metal.run(Indus.compile(source + '0', native: registry.call))
    error = assert_raises(Indus::RequireError) do
      Indus.compile(source + 'VisibilityVendor.internal', native: registry.call)
    end
    assert_includes error.message, 'native singleton visibility call unsupported'
    error = assert_raises(Indus::RequireError) do
      Indus.compile(source + 'VisibilityVendor.respond_to?(:internal)', native: registry.call)
    end
    assert_includes error.message, 'native method reflection unsupported'
    named = source.sub("class << self\n    private :internal\n  end", 'private_class_method :internal')
    assert_equal 0, Indus::Metal.run(Indus.compile(named + '0', native: registry.call))
    assert_raises(Indus::RequireError) { Indus.compile(named + 'VisibilityVendor.internal', native: registry.call) }
  end

  def test_unresolved_send_is_deferred_only_in_method_execution
    registry = -> do
      Indus::Native::Registry.new.tap { _1.reference_instance_methods(:String, names: []) }
    end
    definition = 'def transmit(receiver, message); receiver.send(message, 0, nil); end; '
    assert_equal 0, Indus::Metal.run(Indus.compile(definition + '0', native: registry.call))
    error = assert_raises(Indus::RequireError) do
      Indus.compile(definition + 'transmit("receiver", "message")', native: registry.call)
    end
    assert_includes error.message, 'unproved operation send (unresolved receiver)'
    assert_raises(RuntimeError) { Indus.compile('receiver = "x"; receiver.send(:size)', native: registry.call) }
  end

  def test_deferred_reflection_cannot_mutate_a_folded_class_family
    source = <<~RUBY
      class DeferredFamily; end
      def mutate_family
        DeferredFamily.send(:const_set, :Injected, 42)
      end
      %w[Child].each do |name|
        generated = Class.new(DeferredFamily) {}
        DeferredFamily.const_set(name, generated)
      end
    RUBY
    assert_equal 0, Indus::Metal.run(Indus.compile(source + '0'))
    error = assert_raises(Indus::RequireError) do
      Indus.compile(source + 'mutate_family; puts defined?(DeferredFamily::Injected)')
    end
    assert_includes error.message, 'namespace/reflective receiver DeferredFamily'
    hook = source.sub('def mutate_family', 'def DeferredFamily.inherited(child)')
    assert_raises(RuntimeError) { Indus.compile(hook + '0') }
    effect = source.sub('def mutate_family', 'def (puts "declaration effect").mutate_family')
    assert_raises(RuntimeError) { Indus.compile(effect + '0') }
  end

  def test_presence_fold_keeps_match_effects_and_cuts_only_proven_dead_declarations
    source = <<~RUBY
      TARGET = "arm64".freeze
      FROZEN_TARGET = "arm64".freeze
      class PlatformVendor
        PRESENT = 42
        if FROZEN_TARGET.include?("linux")
          def self.inherited(child); raise "dead platform hook"; end
        end
        unless PlatformVendor.const_defined?(:PRESENT)
          def self.inherited(child); raise "dead hook"; end
        end
        if TARGET =~ /(arm)/
          SELECTED = 1
        else
          def self.const_defined?(*args); false; end
        end
        raise "lost match" unless $1 == "arm"
      end
      raise "lost declaration" unless PlatformVendor::SELECTED == 1
      0
    RUBY
    registry = Indus::Native::Registry.new
    registry.reference_instance_methods(:String, names: [])
    stdout, stderr, status = Open3.capture3(RbConfig.ruby, '-e', source)
    assert status.success?, stderr
    assert_empty stdout
    assert_equal 0, Indus::Metal.run(Indus.compile(source, native: registry))
    error = assert_raises(RuntimeError) do
      Indus.compile(source.sub('PRESENT = 42', 'if false; PRESENT = 42; end'),
        native: Indus::Native::Registry.new.tap { _1.reference_instance_methods(:String, names: []) })
    end
    assert_match(/mutation hooks|intrinsic overrides/, error.message)
    assert_raises(RuntimeError) do
      Indus.compile(source.sub('TARGET = "arm64".freeze', 'TARGET = "arm64"; TARGET.replace("linux")'),
        native: Indus::Native::Registry.new.tap { _1.reference_instance_methods(:String, names: []) })
    end
  end

  def test_unproved_receiver_argument_shape_is_a_reachable_refusal
    source = <<~RUBY
      class FirstShape
        def addr(optional = 1); optional; end
      end
      class OtherShape
        def addr(optional = 2, extra = 3); optional + extra; end
      end
      def query_shape(receiver)
        receiver.addr
      end
    RUBY
    assert_equal 0, Indus::Metal.run(Indus.compile(source + '0'))
    assert_equal 0, Indus::Metal.run(Indus.compile(source + 'raise "resolved shape" unless query_shape(FirstShape.new) == 1; 0'))
    error = assert_raises(Indus::RequireError) do
      Indus.compile(source + 'puts query_shape(FirstShape.new); puts query_shape(OtherShape.new)')
    end
    assert_includes error.message, 'methods differ in parameter shape'
  end

  def test_unsupported_object_copy_is_refused_only_when_reachable
    source = 'class CopyBoundary; def copy; self.clone; end; end; '
    assert_equal 0, Indus::Metal.run(Indus.compile(source + '0'))
    error = assert_raises(Indus::RequireError) { Indus.compile(source + 'CopyBoundary.new.copy') }
    assert_includes error.message, 'dup/clone of an object'
  end

  def run_stdout(source, registry)
    Dir.mktmpdir('indus-wait-output') do |directory|
      output = File.join(directory, 'stdout')
      original = STDOUT.dup
      begin
        STDOUT.reopen(output, 'w')
        Indus::Metal.run(Indus.compile(source, native: registry))
      ensure
        STDOUT.reopen(original)
        original.close
      end
      File.read(output)
    end
  end
  private :run_stdout

  def test_unused_native_arguments_need_no_invented_integer_type
    registry = Indus::Native::Registry.new
    library = Indus::Native::Library.new("/usr/lib/libSystem.B.dylib")
    registry.bind(:absolute, library: library, symbol: "abs", arguments: [:int32], result: :int32)
    source = 'def unused(value); __native_call(:absolute, value); end; 0'
    assert_equal 0, Indus::Metal.run(Indus.compile(source, native: registry))
  end
end
