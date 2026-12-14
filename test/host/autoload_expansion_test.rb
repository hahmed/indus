# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "../../lib/indus"

class AutoloadExpansionTest < Minitest::Test
  def with_load_path(path)
    previous_path = ENV["INDUS_LOAD_PATH"]
    previous_cache = Indus.instance_variable_get(:@load_path)
    ENV["INDUS_LOAD_PATH"] = path
    Indus.instance_variable_set(:@load_path, nil)
    yield
  ensure
    ENV["INDUS_LOAD_PATH"] = previous_path
    Indus.instance_variable_set(:@load_path, previous_cache)
  end

  def expand(src, dir)
    seen = {}
    expanded = Indus.expand_requires(src, dir, seen)
    Indus::Loader.expand_autoloads(expanded, dir, seen)
  end

  def test_inactive_fast_path_returns_source_unchanged
    source = "puts 1 + 2\n"
    assert_same source, Indus::Loader.expand_autoloads(source, Dir.pwd, {})
  end

  def test_unused_autoload_is_never_loaded
    Dir.mktmpdir do |dir|
      with_load_path(dir) do
        source = <<~RUBY
          module M
            autoload :Missing, "does_not_exist_at_all"
          end
          puts "ok"
        RUBY
        expanded = expand(source, dir)
        refute_includes expanded, "autoload"
        assert_includes expanded, "puts \"ok\""
        assert Prism.parse(expanded).success?
      end
    end
  end

  def test_straight_line_direct_read_expands_only_referenced_constant_at_exact_order
    Dir.mktmpdir do |dir|
      File.write("#{dir}/a.rb", "puts :loaded_a\nmodule M\n  class A\n    def self.v = 1\n  end\nend\n")
      File.write("#{dir}/beta.rb", "raise 'must not load beta'\n")
      with_load_path(dir) do
        source = <<~RUBY
          module M
            autoload :A, "a"
            autoload :Beta, "beta"
          end
          puts :before
          puts M::A.v
          puts M::A.v
        RUBY
        expanded = expand(source, dir)
        assert_equal 1, expanded.scan("puts :loaded_a").size
        refute_includes expanded, "must not load beta"
        assert_operator expanded.index("puts :before"), :<, expanded.index("puts :loaded_a")
        assert_operator expanded.index("puts :loaded_a"), :<, expanded.index("puts M::A.v")
      end
    end
  end

  def test_any_delayed_def_branch_or_rescue_read_refuses_even_for_pure_or_missing_files
    Dir.mktmpdir do |dir|
      File.write("#{dir}/pure_a.rb", "module M\n  class A; end\nend\n")
      File.write("#{dir}/effect.rb", "puts :loaded_effect\nmodule M\n  class Effect; end\nend\n")
      with_load_path(dir) do
        # Lane 06 CE2a: pure autoload in uncalled def MUST refuse (never hoist or mutate autoload?)
        pure_in_def = <<~RUBY
          module M
            autoload :A, "pure_a"
          end
          def uncalled = M::A
          puts M.autoload?(:A).inspect
        RUBY
        error = assert_raises(Indus::RequireError) { expand(pure_in_def, dir) }
        assert_includes error.message, "delayed or conditional autoload trigger"

        # Lane 06 CE3: missing file in uncalled def refuses cleanly before touching disk
        missing_in_def = <<~RUBY
          module M
            autoload :Missing, "definitely_missing_999"
          end
          def uncalled = M::Missing
          puts :done
        RUBY
        error = assert_raises(Indus::RequireError) { expand(missing_in_def, dir) }
        assert_includes error.message, "delayed or conditional autoload trigger"

        branched = <<~RUBY
          module M
            autoload :Effect, "effect"
          end
          if ENV["RUN"]
            M::Effect
          end
        RUBY
        error = assert_raises(Indus::RequireError) { expand(branched, dir) }
        assert_includes error.message, "delayed or conditional autoload trigger"

        rescued = <<~RUBY
          module M
            autoload :Effect, "effect"
          end
          begin
            M::Effect
          rescue StandardError
          end
        RUBY
        error = assert_raises(Indus::RequireError) { expand(rescued, dir) }
        assert_includes error.message, "delayed or conditional autoload trigger"
      end
    end
  end

  def test_earlier_expression_effect_before_constant_read_refuses
    Dir.mktmpdir do |dir|
      File.write("#{dir}/a.rb", "puts :loaded_a\nmodule M\n  class A\n    def self.v = 1\n  end\nend\n")
      with_load_path(dir) do
        source = <<~RUBY
          module M
            autoload :A, "a"
          end
          def tap_before
            puts :before
            0
          end
          puts(tap_before, M::A.v)
        RUBY
        error = assert_raises(Indus::RequireError) { expand(source, dir) }
        assert_includes error.message, "earlier expression effects"

        parens = <<~RUBY
          module M
            autoload :A, "a"
          end
          x = (puts :before; M::A.v)
        RUBY
        error = assert_raises(Indus::RequireError) { expand(parens, dir) }
        assert_includes error.message, "earlier expression effects"

        # Lane 06 blocking oracle: class/module body triggers MUST refuse BEFORE touching disk
        # so item.rb is never spliced before `class Sub` creates Sub (where defined?(Sub) == "constant").
        class_body_read = <<~RUBY
          autoload :Item, "definitely_missing_class_body_999"
          class Sub
            Item
          end
        RUBY
        error = assert_raises(Indus::RequireError) { expand(class_body_read, dir) }
        assert_includes error.message, "earlier expression effects"

        class_body_after_lit = <<~RUBY
          autoload :Item, "definitely_missing_class_body_999"
          class Sub
            1
            Item
          end
        RUBY
        error = assert_raises(Indus::RequireError) { expand(class_body_after_lit, dir) }
        assert_includes error.message, "earlier expression effects"

        # Header trigger `class Sub < M::A` evaluates M::A before Sub exists in CRuby -> admitted.
        class_header_read = <<~RUBY
          module M
            autoload :A, "a"
          end
          class Sub < M::A
          end
        RUBY
        assert_includes expand(class_header_read, dir), "class A"
      end
    end
  end

  def test_shared_seen_table_between_require_and_autoload
    Dir.mktmpdir do |dir|
      File.write("#{dir}/shared.rb", "puts :shared_once\nmodule M\n  class C1; end\n  class C2; end\nend\n")
      with_load_path(dir) do
        source = <<~RUBY
          module M
            autoload :C1, "shared"
            autoload :C2, "shared"
          end
          p M::C1
          p M::C2
        RUBY
        expanded = expand(source, dir)
        assert_equal 1, expanded.scan("puts :shared_once").size

        already_required = <<~RUBY
          require "shared"
          module M
            autoload :C1, "shared"
          end
          p M::C1
        RUBY
        expanded2 = expand(already_required, dir)
        assert_equal 1, expanded2.scan("puts :shared_once").size
      end
    end
  end

  def test_autoload_cycle_and_local_collision_refuse_explicitly
    Dir.mktmpdir do |dir|
      File.write("#{dir}/cyc_a.rb", "puts :in_a\nM::B\nmodule M\n  A = 1\nend\n")
      File.write("#{dir}/cyc_b.rb", "puts :in_b\nM::A\nmodule M\n  B = 2\nend\n")
      File.write("#{dir}/loc.rb", "x = 2\nmodule M\n  class L; end\nend\n")
      with_load_path(dir) do
        cycle = <<~RUBY
          module M
            autoload :A, "cyc_a"
            autoload :B, "cyc_b"
          end
          p M::A
        RUBY
        error = assert_raises(Indus::RequireError) { expand(cycle, dir) }
        assert_includes error.message, "autoload cycle"

        collision = <<~RUBY
          x = 1
          module M
            autoload :L, "loc"
          end
          p M::L
          p x
        RUBY
        error = assert_raises(Indus::RequireError) { expand(collision, dir) }
        assert_includes error.message, "local variable collision"
      end
    end
  end

  def test_defined_const_defined_and_autoload_query_straight_line_and_dynamic_refusal
    Dir.mktmpdir do |dir|
      File.write("#{dir}/loaded.rb", "module M\n  class Loaded; end\nend\n")
      with_load_path(dir) do
        straight = <<~RUBY
          module M
            autoload :Loaded, "loaded"
            autoload :Unloaded, "never_exists"
          end
          a = defined?(M::Unloaded)
          b = M.const_defined?(:Unloaded)
          c = M.autoload?(:Unloaded)
          d = M.autoload?(:Loaded)
          p M::Loaded
          e = M.autoload?(:Loaded)
        RUBY
        expanded = expand(straight, dir)
        assert_includes expanded, 'a = "constant"'
        assert_includes expanded, "b = true"
        assert_includes expanded, 'c = "never_exists"'
        assert_includes expanded, 'd = "loaded"'
        assert_includes expanded, "e = nil"

        # Lane 06 CE2b: dynamic defined?/const_defined? MUST refuse (never fall through to nil/false)
        dyn_defined = "module M\n  autoload :U, 'never_exists'\nend\ndef check = defined?(M::U)\n"
        assert_raises(Indus::RequireError) { expand(dyn_defined, dir) }

        dyn_const_defined = "module M\n  autoload :U, 'never_exists'\nend\ndef check = M.const_defined?(:U)\n"
        assert_raises(Indus::RequireError) { expand(dyn_const_defined, dir) }

        # Lane 06 CE2c: subclass inherits autoload? AND custom receiver is NOT rewritten to nil
        inherit_and_custom = <<~RUBY
          class Parent
            autoload :Item, "never_exists"
          end
          class Child < Parent; end
          a = Child.autoload?(:Item)
          b = CustomObj.autoload?(:X)
        RUBY
        expanded2 = expand(inherit_and_custom, dir)
        assert_includes expanded2, 'a = "never_exists"'
        assert_includes expanded2, "b = CustomObj.autoload?(:X)"

        # 2-arg const_defined?(:Item, false) / autoload?(:Item, false) are never falsely folded
        two_arg = <<~RUBY
          class Parent
            autoload :Item, "never_exists"
          end
          class Child < Parent; end
          c = Child.const_defined?(:Item, false)
          d = Child.autoload?(:Item, false)
        RUBY
        expanded3 = expand(two_arg, dir)
        assert_includes expanded3, "c = Child.const_defined?(:Item, false)"
        assert_includes expanded3, "d = Child.autoload?(:Item, false)"
      end
    end
  end

  def test_user_global_inherited_and_metaprogrammed_autoload_overrides_are_never_hijacked
    Dir.mktmpdir do |dir|
      with_load_path(dir) do
        # Lane 06 CE1: top-level def autoload
        top_def = "def autoload(c, p); [:custom_top, c, p]; end\nautoload :Foo, 'bar'\n"
        assert_includes expand(top_def, dir), "autoload :Foo, 'bar'"

        mod_reopen = "class Module\n  def autoload(c, p); [c, p]; end\nend\nmodule M\n  autoload :Foo, 'bar'\nend\n"
        assert_includes expand(mod_reopen, dir), "autoload :Foo, 'bar'"

        ext_mod = "module Custom\n  extend Helper\n  autoload :Thing, 'keep'\nend\n"
        assert_includes expand(ext_mod, dir), "autoload :Thing, 'keep'"

        inherited = <<~RUBY
          class Parent
            def self.autoload(c, p); [c, p]; end
          end
          class Child < Parent
            autoload :Foo, "bar"
          end
        RUBY
        assert_includes expand(inherited, dir), 'autoload :Foo, "bar"'

        unknown_super = "class Child < ExternalBase\n  autoload :Foo, 'bar'\nend\n"
        assert_includes expand(unknown_super, dir), "autoload :Foo, 'bar'"

        dsm = "module M\n  define_singleton_method(:autoload) { |c, p| [c, p] }\n  autoload :Foo, 'bar'\nend\n"
        assert_includes expand(dsm, dir), "autoload :Foo, 'bar'"
      end
    end
  end

  def test_subclass_ancestor_lookup_top_level_qualification_and_reopening
    Dir.mktmpdir do |dir|
      File.write("#{dir}/parent_const.rb", "class Base\n  class Item; end\nend\n")
      File.write("#{dir}/nested_b.rb", "module A\n  module B\n    class X; end\n  end\nend\n")
      File.write("#{dir}/reopen.rb", "module M\n  class Reopen\n    def self.from_file = 7\n  end\nend\n")
      with_load_path(dir) do
        # Lane 06 CE4: subclass constant lookup (straight-line direct read via Sub::Item)
        sub_src = <<~RUBY
          class Base
            autoload :Item, "parent_const"
          end
          class Sub < Base
          end
          p Sub::Item
        RUBY
        assert_includes expand(sub_src, dir), "class Item; end"

        qual_src = <<~RUBY
          module A; end
          module Outer
            module A::B
              autoload :X, "nested_b"
            end
          end
          p A::B::X
        RUBY
        assert_includes expand(qual_src, dir), "class X; end"

        reopen_src = <<~RUBY
          module M
            autoload :Reopen, "reopen"
          end
          class M::Reopen
            def self.from_main = 8
          end
          puts M::Reopen.from_file + M::Reopen.from_main
        RUBY
        expanded = expand(reopen_src, dir)
        assert_includes expanded, "def self.from_file = 7"
        assert_includes expanded, "def self.from_main = 8"

        nested_reopen_src = <<~RUBY
          module M
            autoload :Reopen, "reopen"
          end
          module M
            class Reopen
              def self.from_main = 8
            end
          end
        RUBY
        error = assert_raises(Indus::RequireError) { expand(nested_reopen_src, dir) }
        assert_includes error.message, "earlier expression effects"
      end
    end
  end
end
