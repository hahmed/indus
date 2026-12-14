require "minitest/autorun"
require_relative "../../lib/indus"

class ModuleSilentSkipGuardTest < Minitest::Test
  def test_observable_module_silent_skips_refuse
    refusal_cases = {
      module_node_extended_callback: <<~RUBY,
        LOG = []
        module Hook
          def self.extended(base) = LOG << [:extended, base.to_s]
        end
        module M
          extend Hook
        end
        p LOG
      RUBY
      module_node_included_callback: <<~RUBY,
        LOG = []
        module Hook
          def self.included(base) = LOG << [:included, base.to_s]
        end
        module M
          include Hook
        end
        p LOG
      RUBY
      module_node_unknown_bare_call: <<~RUBY,
        LOG = []
        module M
          def self.register(tag) = LOG << tag
          register :ready
        end
        p LOG
      RUBY
      module_node_runtime_effect_call: <<~RUBY,
        LOG = []
        module M
          LOG << :ran
        end
        p LOG
      RUBY
      module_node_control_flow_statement: <<~RUBY,
        module M
          if true
            def hi = :ok
          end
        end
      RUBY
      module_node_invalid_attr_reader_arg: <<~RUBY,
        module M
          attr_reader :"bad-name"
        end
      RUBY
      include_with_append_features_override: <<~RUBY,
        LOG = []
        module Tracked
          def self.append_features(base)
            LOG << [:append, base.to_s]
            super
          end
          def hi = :ok
        end
        class Host
          include Tracked
        end
        p [LOG, Host.new.hi]
      RUBY
      prepend_with_prepend_features_override: <<~RUBY,
        LOG = []
        module Tracked
          def self.prepend_features(base)
            LOG << [:prepend, base.to_s]
            super
          end
          def hi = :ok
        end
        class Host
          prepend Tracked
        end
        p [LOG, Host.new.hi]
      RUBY
      extended_append_features_override: <<~RUBY,
        module Proto
          def append_features(base)
            super
          end
        end
        module M
          extend Proto
          def hi = :ok
        end
        class Host
          include M
        end
      RUBY
      top_level_include_with_append_features_override: <<~RUBY,
        module Tracked
          def self.append_features(base) = super
          def hi = :ok
        end
        include Tracked
      RUBY
      class_prepend_with_prepended_callback: <<~RUBY,
        LOG = []
        module Hook
          def self.prepended(base) = LOG << base.to_s
          def hi = :ok
        end
        class Host
          prepend Hook
        end
      RUBY
      extend_with_extend_object_override: <<~RUBY,
        LOG = []
        module H
          def self.extend_object(o) = (LOG << :eo; super)
          def m = :ok
        end
        class C
          extend H
        end
        p [LOG, C.m]
      RUBY
      top_level_include_with_included_callback: <<~RUBY,
        LOG = []
        module H
          def self.included(b) = LOG << :inc
          def m = :ok
        end
        include H
        p [LOG, m]
      RUBY
      singleton_class_include_with_included_callback: <<~RUBY,
        LOG = []
        module H
          def self.included(b) = LOG << :inc
          def m = :ok
        end
        class C
          class << self
            include H
          end
        end
        p [LOG, C.m]
      RUBY
      singleton_class_include_nested_path_append_features: <<~RUBY,
        module Outer
          module H
            def self.append_features(b) = super
            def m = :ok
          end
        end
        class C
          class << self
            include Outer::H
          end
        end
      RUBY
      module_node_alias_missing_target_refused: <<~RUBY,
        module M
          alias bar missing_method
        end
        class C
          include M
        end
      RUBY
    }

    refusal_cases.each do |name, source|
      assert_raises(StandardError, "expected refusal for #{name}") { Indus.compile(source) }
    end
  end

  def test_structural_module_hook_still_compiles
    source = <<~RUBY
      module Tr
        module CM
          def cm = :ok
        end
        def self.included(base)
          base.extend(CM)
        end
      end
      class A
        include Tr
      end
      p A.cm
    RUBY
    assert Indus.compile(source)
  end
end
