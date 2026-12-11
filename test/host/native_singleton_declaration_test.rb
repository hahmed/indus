require "minitest/autorun"
require "prism"
require_relative "../../lib/indus/ir"
require_relative "../../lib/indus/namespaces"
require_relative "../../lib/indus/bootstrap_classes"
require_relative "../../lib/indus/native"
require_relative "../../lib/indus/pretype"
require_relative "../../lib/indus/lower"

class NativeSingletonDeclarationTest < Minitest::Test
  FAMILY = <<~RUBY
    module Family
      class Base
        %w(A).each do |name|
          child = Class.new(self) { define_method(:tag) { name } }
          const_set(name, child)
        end
      end
    end
  RUBY

  def expand(body)
    ast = Prism.parse(FAMILY + "class NativeFixture\nclass << self\n#{body}\nend\nend\n").value
    # Exercise the NEW allocated-class path, NOT legacy opaque-class admission.
    Indus::BootstrapClasses.new(singleton_classes: [:NativeFixture]).expand(ast)
  end

  def test_ordinary_receiverless_singleton_definitions_are_admitted
    assert_instance_of Prism::ProgramNode, expand("def digest(algorithm, key, data); new(key, algorithm).digest; end")
  end

  def test_reserved_singleton_overrides_are_refused_even_without_explicit_receiver
    %w[new name to_s inspect superclass].each do |name|
      error = assert_raises(RuntimeError) { expand("def #{name}(*args); 42; end") }
      assert_includes error.message, "external singleton mutation unsupported"
    end
  end

  def test_effects_aliases_nested_receivers_and_hooks_are_refused
    ["$effect = 1; def digest; 0; end", "def digest; 0; end; alias result digest", "def self.nested; 0; end"].each do |body|
      error = assert_raises(RuntimeError) { expand(body) }
      assert_includes error.message, "external singleton mutation unsupported"
    end
    error = assert_raises(RuntimeError) { expand("def inherited(child); end") }
    assert_includes error.message, "mutation hooks or overrides"
  end

  def test_arbitrary_object_eigenclass_is_not_a_registered_class_local_self
    ast = Prism.parse(FAMILY + "object = Object.new; class << object; def result; 0; end; end").value
    error = assert_raises(RuntimeError) { Indus::BootstrapClasses.new(singleton_classes: [:NativeFixture]).expand(ast) }
    assert_includes error.message, "external singleton mutation unsupported"
  end

  def test_implicit_constructor_uses_real_allocation_but_custom_constructor_remains_a_call
    source = <<~RUBY
      class AllocatedFixture
        def initialize(value); @value = value; end
        def result; @value; end
        class << self
          def result(value)
            object = new(value)
            object.result
          end
        end
      end
      class CustomFixture
        def self.new(value); "custom:" + value; end
        def self.result(value)
          object = new(value)
          object
        end
      end
      AllocatedFixture.result("x")
      CustomFixture.result("x")
    RUBY
    functions = Indus::Lower.new(source).run
    allocated = functions.find { _1.name == :"AllocatedFixture.result" }
    custom = functions.find { _1.name == :"CustomFixture.result" }
    assert allocated.all.any? { _1.op == :onew && _1.args[0].name == :AllocatedFixture }
    refute custom.all.any? { _1.op == :onew }
    assert custom.all.any? { _1.op == :call && _1.args[0].name == :"CustomFixture.new" }
  end
end
