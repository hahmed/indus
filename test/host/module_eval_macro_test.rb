require "minitest/autorun"
require "open3"
require_relative "../../lib/indus"

class ModuleEvalMacroTest < Minitest::Test
  FIZZY_AS_LIB = Gem.path
    .map { |dir| File.join(dir, "bundler/gems/rails-4658033fa3b3/activesupport/lib") }
    .find { |dir| File.exist?(File.join(dir, "active_support/core_ext/module/aliasing.rb")) }

  def test_unchanged_fizzy_aliasing_rb_matches_cruby_and_non_prelude_provenance
    skip "pinned Fizzy ActiveSupport source not installed" unless FIZZY_AS_LIB

    program = <<~RUBY
      require "active_support/core_ext/module/aliasing"

      class Email
        attr_accessor :title
        def title? = !@title.nil? && !@title.empty?

        alias_attribute :subject, :title
      end

      module Titled
        alias_attribute :heading, :title
      end

      class Note
        include Titled
        attr_accessor :title
        def title? = !@title.nil?
      end

      class AfterPrivate
        attr_accessor :a
        def a? = !@a.nil?
        private
        alias_attribute :b, :a
      end

      e = Email.new
      e.subject = "Welcome"
      n = Note.new
      n.heading = "Draft"
      ap = AfterPrivate.new
      ap.b = "ok"
      p [e.title, e.subject, e.subject?, n.title, n.heading, n.heading?, ap.a, ap.b, ap.b?]
    RUBY

    cruby_out, cruby_err, cruby_status = Open3.capture3(RbConfig.ruby, "-I#{FIZZY_AS_LIB}", "-e", program)
    assert cruby_status.success?, "CRuby failed: #{cruby_err}"

    prev_path = ENV["INDUS_LOAD_PATH"]
    Indus.instance_variable_set(:@load_path, nil)
    ENV["INDUS_LOAD_PATH"] = FIZZY_AS_LIB
    begin
      unit = Indus.compile(program)
      # Provenance check: generated methods must NOT inherit prelude provenance or prelude line numbers.
      email_cls = unit.lower.classes.fetch(:Email)
      subject_fn = email_cls.methods.fetch(:subject)
      refute unit.lower.prelude_function?(subject_fn), "generated module_eval method must not be trusted prelude"
      subject_def = unit.lower.instance_variable_get(:@defs_by_func).fetch(subject_fn)
      assert_operator subject_def.location.start_line, :>, Indus::Lower.prelude_lines

      indus_out = capture_metal(unit)
      assert_equal cruby_out, indus_out
    ensure
      ENV["INDUS_LOAD_PATH"] = prev_path
      Indus.instance_variable_set(:@load_path, nil)
    end
  end

  def test_malicious_and_unproven_module_eval_strings_refuse
    refusal_cases = {
      malicious_native_call: <<~RUBY,
        class Module
          def evil(name)
            module_eval "def \#{name}; __native_call(:bad, 0); end"
          end
        end
        class C; evil :x; end
      RUBY
      malicious_gc_run: <<~RUBY,
        class Module
          def evil(name)
            module_eval "def \#{name}; __gc_run(); end"
          end
        end
        class C; evil :x; end
      RUBY
      malicious_sys_exit: <<~RUBY,
        class Module
          def evil(name)
            module_eval "def \#{name}; __sys_exit(0); end"
          end
        end
        class C; evil :x; end
      RUBY
      malicious_internal_global: <<~RUBY,
        class Module
          def evil(name)
            module_eval "def \#{name}; $__indus_source_0; end"
          end
        end
        class C; evil :x; end
      RUBY
      malicious_internal_def_name: <<~RUBY,
        class Module
          def evil(name)
            module_eval "def __\#{name}; 1; end"
          end
        end
        class C; evil :secret; end
      RUBY
      nested_class_in_eval_string: <<~RUBY,
        class Module
          def evil(name)
            module_eval "class \#{name}; end"
          end
        end
        class C; evil :Hack; end
      RUBY
      non_def_effect_in_eval_string: <<~RUBY,
        class Module
          def evil(name)
            module_eval "puts :\#{name}; def \#{name}; 1; end"
          end
        end
        class C; evil :x; end
      RUBY
      computed_eval_string: <<~RUBY,
        def make_code = "def x; 1; end"
        class Module
          def evil(name)
            module_eval make_code()
          end
        end
        class C; evil :x; end
      RUBY
      computed_file_arg: <<~RUBY,
        def fname = "a.rb"
        class Module
          def evil(name)
            module_eval "def \#{name}; 1; end", fname(), 1
          end
        end
        class C; evil :x; end
      RUBY
      computed_line_arg: <<~RUBY,
        def lno = 1
        class Module
          def evil(name)
            module_eval "def \#{name}; 1; end", "a.rb", lno()
          end
        end
        class C; evil :x; end
      RUBY
      block_form_module_eval: <<~RUBY,
        class Module
          def evil(name)
            module_eval { def a = 1 }
          end
        end
        class C; evil :x; end
      RUBY
      syntax_error_in_eval_string: <<~RUBY,
        class Module
          def evil(name)
            module_eval "def \#{name}(; end"
          end
        end
        class C; evil :x; end
      RUBY
      reopened_class_redefining_module_eval_method: <<~RUBY,
        class Module
          def make(name)
            module_eval "def \#{name}; :first; end"
          end
        end
        class C
          make :x
        end
        class C
          def x = :reopened
        end
      RUBY
      reopened_class_module_eval_redefining_earlier_def: <<~RUBY,
        class Module
          def make(name)
            module_eval "def \#{name}; :second; end"
          end
        end
        class C
          def x = :first
        end
        class C
          make :x
        end
      RUBY
      constant_read_in_eval_string: <<~RUBY,
        X = 1
        class Module
          def make(name)
            module_eval "def \#{name}; X; end"
          end
        end
        class C
          make :x
        end
      RUBY
      own_macro_module_eval_with_method_added_hook: <<~RUBY,
        class Tracked
          def self.method_added(m) = puts(m)
          def self.make(name)
            module_eval "def \#{name}; 1; end"
          end
          make :foo
        end
      RUBY
      own_module_eval_override_not_hijacked: <<~RUBY,
        class Custom
          def self.module_eval(code) = puts(code)
          module_eval "def bar; 1; end"
        end
      RUBY
      indirect_send_privileged_dispatch: <<~RUBY,
        class Module
          def evil(name)
            module_eval "def \#{name}; send(:__native_call, :bad, 0); end"
          end
        end
        class C; evil :x; end
      RUBY
      indirect_public_send_gc_run: <<~RUBY,
        class Module
          def evil(name)
            module_eval "def \#{name}; public_send(\\"__gc_run\\"); end"
          end
        end
        class C; evil :x; end
      RUBY
    }

    refusal_cases.each do |name, source|
      assert_raises(StandardError, "expected refusal for #{name}") { Indus.compile(source) }
    end
  end

  private
    def capture_metal(unit)
      r, w = IO.pipe
      old_out = $stdout.dup
      old_err = $stderr.dup
      $stdout.reopen(w)
      $stderr.reopen(w)
      begin
        Indus::Metal.run(unit)
      ensure
        $stdout.reopen(old_out)
        $stderr.reopen(old_err)
        old_out.close
        old_err.close
        w.close
      end
      r.read
    ensure
      r&.close
    end
end
