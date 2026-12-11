require "minitest/autorun"
require "tmpdir"
require_relative "../../lib/indus"

# Synthetic nonallocating C callback identity: this tests binding metadata only,
# never an original Date method body or an allocating C -> managed callback.
class DeferredMethodTest < Minitest::Test
  def setup
    @directory = Dir.mktmpdir("indus-method-binding-")
    source = File.join(@directory, "fixture.c")
    library = File.join(@directory, "fixture.dylib")
    File.write(source, <<~C)
      #include <stdio.h>
      static int root_state;
      void *root_open(void) { return &root_state; }
      void root_close(void *p) { (void)p; fprintf(stderr, "fixture root close %d\\n", ++root_state); }
      static void sample_callback(void) {}
      void *sample_pointer(void) { return (void *)&sample_callback; }
      void *null_pointer(void) { return (void *)0; }
    C
    # Explicit fixture preparation, before application compilation.
    assert system("clang", "-dynamiclib", "-o", library, source)
    @registry = Indus::Native::Registry.new
    provider = Indus::Native::Library.new(library)
    @registry.bind(:sample_pointer, library: provider, symbol: "sample_pointer", arguments: [], result: :pointer)
    @registry.bind(:null_pointer, library: provider, symbol: "null_pointer", arguments: [], result: :pointer)
    @registry.bind(:root_open, library: provider, symbol: "root_open", arguments: [], result: :pointer)
    @registry.bind(:root_close, library: provider, symbol: "root_close", arguments: [:pointer], result: :void)
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def declare(key, name:, kind: :singleton, arity: 0, visibility: :public)
    @registry.deferred_method(key, owner: :Example, name: name, kind: kind, arity: arity,
      visibility: visibility, source_function: :sample_callback, callback_key: :sample_pointer)
  end

  def test_real_callback_word_publication_visibility_aliases_and_gc
    declare(:one, name: :sample)
    declare(:two, name: :alias_sample)
    declare(:hidden, name: :internal, kind: :instance, visibility: :private)
    source = <<~RUBY
      class Example; end
      raise "early method" if Example.respond_to?(:sample)
      raise "early instance" if Example.private_method_defined?(:internal)
      __native_method_register(:one, __native_call(:sample_pointer))
      __native_method_register(:two, __native_call(:sample_pointer))
      __native_method_register(:hidden, __native_call(:sample_pointer))
      GC.start
      raise "late method" unless Example.respond_to?(:sample)
      raise "alias" unless Example.respond_to?(:alias_sample)
      raise "private" unless Example.private_method_defined?(:internal)
      raise "private visibility lost" if Example.public_method_defined?(:internal)
      begin
        __native_method_register(:one, __native_call(:sample_pointer))
        raise "duplicate escaped"
      rescue RuntimeError
      end
      0
    RUBY
    unit = Indus.compile(source, native: @registry)
    assert_equal 0, Indus::Metal.run(unit)
    assert unit.lower.funcs.key?(:"Example.sample")
    assert unit.lower.classes.fetch(:Example).hidden[:internal]
    slot = unit.globals.fetch(:__native_method_one)
    refute unit.asm.gc_globals.any? { _1[0] == slot }
  end

  def test_body_is_present_but_explicitly_unavailable
    declare(:one, name: :sample, arity: 1)
    error = assert_raises(Indus::RequireError) do
      Indus.compile('class Example; end; Example.sample(1)', native: @registry)
    end
    assert_includes error.message, "sample_callback"
    assert_includes error.message, "native method unavailable"
  end

  def test_super_forwarding_uses_reassigned_parameters
    unit = Indus.compile(<<~RUBY)
      class Parent
        def id(value); value; end
      end
      class Child < Parent
        def id(value)
          value = 99
          super
        end
      end
      raise "stale super argument" unless Child.new.id(1) == 99
      0
    RUBY
    assert_equal 0, Indus::Metal.run(unit)
  end

  def test_super_forwarding_object_equality_uses_reassigned_parameter
    unit = Indus.compile(<<~RUBY)
      class Parent; end
      class Child < Parent
        def ==(other)
          other = self
          super
        end
      end
      raise "forwarding equality" unless Child.new == Child.new
      0
    RUBY
    assert_equal 0, Indus::Metal.run(unit)
  end

  def test_super_block_is_deferred_but_cannot_be_silently_dropped
    source = <<~RUBY
      class Parent; def run; 1; end; end
      class Child < Parent
        def run
          super { 99 }
        end
      end
      0
    RUBY
    assert_equal 0, Indus::Metal.run(Indus.compile(source))
    error = assert_raises(Indus::RequireError) { Indus.compile(source + "Child.new.run") }
    assert_includes error.message, "super with block unsupported"
  end

  def test_unproved_super_binding_defers_a_valid_unused_ruby_definition
    source = <<~RUBY
      class Parent; end
      class Child < Parent
        def coerce(other)
          super
        end
      end
      0
    RUBY
    assert_equal 0, Indus::Metal.run(Indus.compile(source))
    error = assert_raises(Indus::RequireError) { Indus.compile(source + "Child.new.coerce(1)") }
    assert_includes error.message, "unproved super binding"
    assert_includes error.message, "coerce above Child"
  end

  def test_runtime_singleton_tombstone_preserves_parent_and_user_override
    @registry.singleton_undef(:child_sample, owner: :Child, name: :sample)
    unit = Indus.compile(<<~RUBY, native: @registry)
      class Example; def self.sample; 42; end; end
      class Child < Example; end
      class Override < Child; def self.sample; 99; end; end
      raise "before undef" unless Child.sample == 42
      __native_singleton_undef(:child_sample)
      begin
        Child.sample
        raise "undef fell back"
      rescue NoMethodError
      end
      raise "parent changed" unless Example.sample == 42
      raise "override hijacked" unless Override.sample == 99
      0
    RUBY
    assert_equal 0, Indus::Metal.run(unit)
  end

  def test_native_parent_after_undef_is_no_method_not_parent_body_refusal
    declare(:one, name: :sample)
    @registry.singleton_undef(:child_sample, owner: :Child, name: :sample)
    unit = Indus.compile(<<~RUBY, native: @registry)
      class Example; end
      class Child < Example; end
      __native_method_register(:one, __native_call(:sample_pointer))
      raise "before presence" unless Child.respond_to?(:sample)
      __native_singleton_undef(:child_sample)
      raise "tombstone presence" if Child.respond_to?(:sample)
      begin
        Child.sample
        raise "undef fell back"
      rescue NoMethodError
      end
      0
    RUBY
    assert_equal 0, Indus::Metal.run(unit)
  end

  def test_native_parent_before_undef_refuses_uncatchably
    @registry.root(:fixture_root, allocate: :root_open, release: :root_close)
    declare(:one, name: :sample)
    @registry.singleton_undef(:child_sample, owner: :Child, name: :sample)
    unit = Indus.compile(<<~RUBY, native: @registry)
      class Example; end
      class Child < Example; end
      __native_root_allocate(:fixture_root)
      begin
        Child.sample
      rescue Exception
        0
      end
      0
    RUBY
    log = File.join(@directory, "fatal.log")
    pid = fork do
      $stderr.reopen(log, "w")
      Indus::Metal.run(unit)
      exit! 0
    end
    _, status = Process.wait2(pid)
    assert_equal 1, status.exitstatus
    assert_includes File.read(log), "sample_callback"
    assert_equal 1, File.read(log).scan("fixture root close 1").size
  end

  def test_forged_callback_word_refuses
    declare(:one, name: :sample)
    error = assert_raises(RuntimeError) do
      Indus.compile('class Example; end; __native_method_register(:one, 1)', native: @registry)
    end
    assert_includes error.message, "registered native source pointer getter"
  end
end
