require "minitest/autorun"
require_relative "../../lib/indus"

class ModuleAttrAccessorsTest < Minitest::Test
  def test_synthesized_module_attr_def_has_non_prelude_provenance
    source = <<~RUBY
      module Buffering
        attr_accessor :sync
      end
      class Socket
        include Buffering
      end
      s = Socket.new
      s.sync = true
      p s.sync
    RUBY

    unit = Indus.compile(source)
    lower = unit.lower
    sync_fn = lower.classes.fetch(:Socket).methods.fetch(:sync)
    refute lower.prelude_function?(sync_fn), "synthesized module attr method must not be trusted prelude"
    sync_def = lower.instance_variable_get(:@defs_by_func).fetch(sync_fn)
    assert_operator sync_def.location.start_line, :>, Indus::Lower.prelude_lines
  end

  def test_unproven_module_attr_patterns_refuse
    refusal_cases = {
      method_added_hook_in_same_module: <<~RUBY,
        module M
          def self.method_added(m) = puts(m)
          attr_accessor :sync
        end
      RUBY
      method_added_hook_in_reopened_module: <<~RUBY,
        module M
          def self.method_added(m) = puts(m)
        end
        module M
          attr_accessor :sync
        end
      RUBY
      own_singleton_attr_accessor_override: <<~RUBY,
        module M
          def self.attr_accessor(*names) = puts(names.size)
          attr_accessor :sync
        end
      RUBY
      extend_conflict_in_module: <<~RUBY,
        module Ext
          def attr_accessor(*names) = nil
        end
        module M
          extend Ext
          attr_accessor :sync
        end
      RUBY
      attr_under_private_visibility: <<~RUBY,
        module M
          private
          attr_reader :secret
        end
      RUBY
      attr_under_protected_visibility: <<~RUBY,
        module M
          protected
          attr_writer :secret
        end
      RUBY
      attr_under_bare_module_function: <<~RUBY,
        module M
          module_function
          attr_accessor :sync
        end
      RUBY
      attr_with_block: <<~RUBY,
        module M
          attr_reader(:x) { 1 }
        end
      RUBY
      attr_with_no_args: <<~RUBY,
        module M
          attr_reader
        end
      RUBY
      attr_with_computed_arg: <<~RUBY,
        def pick = :x
        module M
          attr_reader pick()
        end
      RUBY
      attr_with_invalid_identifier: <<~RUBY,
        module M
          attr_accessor :"1bad"
        end
      RUBY
      instance_variables_on_unset_module_attr_refused: <<~RUBY,
        module Buffering
          attr_accessor :sync
        end
        class Socket
          include Buffering
        end
        p Socket.new.instance_variables
      RUBY
      module_alias_with_super_refused: <<~RUBY,
        module M
          def foo = super
          alias bar foo
        end
      RUBY
      module_alias_with_extend_refused: <<~RUBY,
        module Ext
          def method_added(m) = puts(m)
        end
        module M
          extend Ext
          def foo = 1
          alias bar foo
        end
      RUBY
      singleton_class_method_added_refuses_attr: <<~RUBY,
        module M
          class << self
            def method_added(m) = puts(m)
          end
          attr_accessor :sync
        end
      RUBY
      singleton_class_attr_override_refuses_attr: <<~RUBY,
        module M
          class << self
            def attr_accessor(*names) = nil
          end
          attr_accessor :sync
        end
      RUBY
      reflective_class_instance_variables_refused: <<~RUBY,
        module Buffering
          attr_accessor :sync
        end
        class ReflectiveSocket
          include Buffering
          def read_dyn(k) = instance_variable_get(k)
        end
        s = ReflectiveSocket.new
        s.read_dyn(:@other)
        p s.instance_variables
      RUBY
      singleton_class_include_attr_override_refused: <<~RUBY,
        LOG = []
        module Proto
          def attr_accessor(*args)
            LOG << :override
          end
        end
        module M
          class << self
            include Proto
          end
          attr_accessor :x
        end
        class C
          include M
        end
        p [LOG, C.new.x]
      RUBY
      singleton_class_include_method_added_refuses_alias: <<~RUBY,
        module Proto
          def method_added(m) = puts(m)
        end
        module M
          class << self
            include Proto
          end
          def foo = 1
          alias bar foo
        end
      RUBY
      singleton_class_prepend_attr_override_refused: <<~RUBY,
        module Proto
          def attr_accessor(*args) = nil
        end
        module M
          class << self
            prepend Proto
          end
          attr_accessor :x
        end
      RUBY
      singleton_class_extend_method_added_refuses_attr_and_alias: <<~RUBY,
        module Proto
          def method_added(m) = puts(m)
        end
        module M
          class << self
            extend Proto
          end
          attr_accessor :x
        end
      RUBY
      singleton_class_prepend_method_added_refuses_alias: <<~RUBY,
        module Proto
          def method_added(m) = puts(m)
        end
        module M
          class << self
            prepend Proto
          end
          def foo = 1
          alias bar foo
        end
      RUBY
      subclass_instance_variables_on_module_attr_refused: <<~RUBY,
        module M
          attr_accessor :x
        end
        class C
          include M
        end
        class D < C
        end
        p D.new.instance_variables
      RUBY
      reflective_subclass_instance_variables_on_module_attr_refused: <<~RUBY,
        module M
          attr_accessor :x
        end
        class C
          include M
        end
        class D < C
          def read_dyn(k) = instance_variable_get(k)
        end
        d = D.new
        d.x = nil
        d.read_dyn(:@other)
        p d.instance_variables
      RUBY
      subclass_false_set_instance_variables_refused: <<~RUBY,
        module M
          attr_accessor :x
        end
        class C
          include M
        end
        class D < C
        end
        d = D.new
        d.x = false
        p d.instance_variables
      RUBY
    }

    refusal_cases.each do |name, source|
      assert_raises(StandardError, "expected refusal for #{name}") { Indus.compile(source) }
    end
  end
end
