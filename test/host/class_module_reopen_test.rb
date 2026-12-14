require "minitest/autorun"
require_relative "../../lib/indus"

class ClassModuleReopenTest < Minitest::Test
  def test_adversarial_reopened_class_and_module_patterns_refuse
    refusal_cases = {
      class_method_called_in_module_body: <<~RUBY,
        class Class
          def only_for_classes(name)
            attr_reader name
          end
        end
        module M
          only_for_classes :x
        end
      RUBY
      class_method_called_before_definition: <<~RUBY,
        class A
          prop :x
        end
        class Class
          def prop(name)
            attr_reader name
          end
        end
      RUBY
      module_method_called_before_definition: <<~RUBY,
        module M
          prop :x
        end
        class Module
          def prop(name)
            attr_reader name
          end
        end
      RUBY
      override_core_class_method: <<~RUBY,
        class Class
          def new(name)
            attr_reader name
          end
        end
      RUBY
      override_core_module_method: <<~RUBY,
        class Module
          def include(name)
            attr_reader name
          end
        end
      RUBY
      duplicate_reopen_definition: <<~RUBY,
        class Class
          def prop(name)
            attr_reader name
          end
          def prop(name)
            attr_accessor name
          end
        end
      RUBY
      non_def_statement_in_reopened_class: <<~RUBY,
        module Helper; end
        class Class
          include Helper
        end
      RUBY
      singleton_def_in_reopened_module: <<~RUBY,
        class Module
          def self.helper = 1
        end
      RUBY
      explicit_superclass_on_reopened_class: <<~RUBY,
        class Class < Module
          def prop(name) = attr_reader(name)
        end
      RUBY
      nested_top_level_class_reopening: <<~RUBY,
        module Outer
          class ::Class
            def prop(name) = attr_reader(name)
          end
        end
      RUBY
      calling_non_macro_reopened_method: <<~RUBY,
        class Class
          def noisy(name)
            puts name
          end
        end
        class A
          noisy :x
        end
      RUBY
      runtime_call_to_reopened_class_method: <<~RUBY,
        class Class
          def prop(name)
            attr_reader name
          end
        end
        class A; end
        A.prop(:x)
      RUBY
      block_argument_to_reopened_class_macro: <<~RUBY,
        class Class
          def prop(name)
            attr_reader name
          end
        end
        class A
          prop(:x) { puts "ignored?" }
        end
      RUBY
      define_method_inside_module_body_macro: <<~RUBY,
        class Module
          def make_const(name)
            define_method(name) { 1 }
          end
        end
        module M
          make_const :x
        end
      RUBY
      module_own_singleton_method_conflicts_with_module_macro: <<~RUBY,
        class Module
          def prop(name)
            attr_reader name
          end
        end
        module M
          def self.prop(name) = nil
          prop :x
        end
      RUBY
      module_extend_conflicts_with_module_macro: <<~RUBY,
        module Ext
          def prop(name) = puts(name)
        end
        class Module
          def prop(name)
            attr_reader name
          end
        end
        module M
          extend Ext
          prop :x
        end
      RUBY
      class_non_macro_singleton_shadows_reopened_class_macro: <<~RUBY,
        class Class
          def prop(name)
            attr_reader name
          end
        end
        class Base
          def self.prop(name) = puts(name)
        end
        class Sub < Base
          prop :x
        end
      RUBY
      reopened_class_macro_with_method_added_hook: <<~RUBY,
        class Class
          def prop(name)
            attr_reader name
          end
        end
        class Tracked
          def self.method_added(m) = puts(m)
          prop :x
        end
      RUBY
      transitive_future_module_macro_def: <<~RUBY,
        class Module
          def outer(name)
            inner(name)
          end
        end
        module M
          outer :x
        end
        class Module
          def inner(name)
            attr_reader name
          end
        end
      RUBY
      transitive_future_class_macro_via_each: <<~RUBY,
        class Class
          def outer(*names)
            names.each { |n| inner(n) }
          end
        end
        class C
          outer :x
        end
        class Class
          def inner(name)
            attr_reader name
          end
        end
      RUBY
      module_macro_with_method_added_hook: <<~RUBY,
        class Module
          def prop(name)
            attr_reader name
          end
        end
        module Tracked
          def self.method_added(m) = puts(m)
          prop :x
        end
      RUBY
      unknown_keyword_argument: <<~RUBY,
        class Class
          def prop(name, default: nil)
            attr_reader name
          end
        end
        class C
          prop :x, bogus: 1
        end
      RUBY
      kwrest_macro_parameter: <<~RUBY,
        class Class
          def prop(name, **opts)
            attr_reader name
          end
        end
        class C
          prop :x, a: 1
        end
      RUBY
      block_macro_parameter: <<~RUBY,
        class Class
          def prop(name, &blk)
            attr_reader name
          end
        end
        class C
          prop :x
        end
      RUBY
      keyword_splat_at_call_site: <<~RUBY,
        class Class
          def prop(name, default: nil)
            attr_reader name
          end
        end
        class C
          prop :x, **{ default: 1 }
        end
      RUBY
      yielding_singleton_shadows_reopened_class_macro: <<~RUBY,
        class Class
          def prop(name)
            attr_reader name
          end
        end
        class Base
          def self.prop(name)
            yield name
          end
        end
        class Sub < Base
          prop :x
        end
      RUBY
    }

    refusal_cases.each do |name, source|
      assert_raises(StandardError, "expected refusal for #{name}") { Indus.compile(source) }
    end
  end
end
