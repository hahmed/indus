require "minitest/autorun"
require "tmpdir"
require "open3"
require_relative "../../lib/indus"

class NativeInlineClassTest < Minitest::Test
  ALLOCATOR_STAGE = <<~'RUBY'
    def __native_allocate_inline
      __native_word_set(:w0, 10)
      __native_word_set(:w1, 20)
    end
  RUBY

  SOURCE = <<~RUBY
    class InlineFixture
      private
      #{ALLOCATOR_STAGE}
      def initialize(delta)
        raise "allocation stage skipped" unless __native_word_get(:w0) == 10
        __native_word_set(:w0, 10 + delta)
      end
      public
      def total
        __native_word_get(:w0) + __native_word_get(:w1)
      end
    end
  RUBY

  def registry
    Indus::Native::Registry.new.tap do |bindings|
      bindings.words(:InlineFixture, :w0, :w1)
      bindings.inline_class(:InlineFixture, allocator: :__native_allocate_inline, stage_source: ALLOCATOR_STAGE)
    end
  end

  def test_inline_class_permits_helpers_loops_subclasses_allocate_and_gc
    bindings = registry
    program = SOURCE + <<~RUBY
      class InlineChild < InlineFixture; end
      def build(delta); InlineFixture.new(delta); end
      first = build(5)
      child = InlineChild.new(7)
      raw = InlineFixture.allocate
      raw_child = InlineChild.allocate
      raise "allocate stage missed" unless raw.total == 30 && raw_child.total == 30
      i = 0
      while i < 200
        item = build(i)
        raise "loop mismatch" unless item.total == 30 + i
        GC.start if i % 50 == 0
        i += 1
      end
      GC.start
      raise "first corrupted" unless first.total == 35
      raise "child corrupted" unless child.total == 37
      raise "reflection leaked" unless first.instance_variables.empty?
      0
    RUBY
    unit = Indus.compile(program, native: bindings)
    klass = unit.lower.classes.fetch(:InlineFixture)
    assert_equal :int, Indus::Types.ivar_type(:InlineFixture, klass.native_words.fetch(:w0))
    assert_equal :int, Indus::Types.ivar_type(:InlineFixture, klass.native_words.fetch(:w1))
    assert_equal 0, Indus::Metal.run(unit)
  end

  def test_inline_class_requires_declared_words_reserved_allocator_and_stage_source
    bindings = Indus::Native::Registry.new
    error = assert_raises(Indus::Native::Error) do
      bindings.inline_class(:InlineFixture, allocator: :__native_allocate_inline, stage_source: ALLOCATOR_STAGE)
    end
    assert_includes error.message, "requires declared native words"

    bindings.words(:InlineFixture, :w0)
    error = assert_raises(Indus::Native::Error) do
      bindings.inline_class(:InlineFixture, allocator: :allocate_inline, stage_source: ALLOCATOR_STAGE)
    end
    assert_includes error.message, "reserved allocator"

    error = assert_raises(Indus::Native::Error) do
      bindings.inline_class(:InlineFixture, allocator: :__native_allocate_inline, stage_source: "   ")
    end
    assert_includes error.message, "explicit allocator stage source"

    bindings.inline_class(:InlineFixture, allocator: :__native_allocate_inline, stage_source: ALLOCATOR_STAGE)
    assert_raises(Indus::Native::Error) do
      bindings.inline_class(:InlineFixture, allocator: :__native_allocate_inline, stage_source: ALLOCATOR_STAGE)
    end

    bindings.seal
    assert_raises(Indus::Native::Error) do
      bindings.inline_class(:Other, allocator: :__native_allocate_other, stage_source: ALLOCATOR_STAGE)
    end
  end

  def test_inline_class_refuses_allocator_alias_and_forged_empty_body
    replacement = <<~RUBY
      class InlineFixture
        def fake; 0; end
        alias __native_allocate_inline fake
      end
      InlineFixture.new(1)
    RUBY
    error = assert_raises(Indus::Native::Error) do
      Indus.compile(replacement, native: registry)
    end
    assert_includes error.message, "native inline helper alias is unsupported"

    forged = <<~RUBY
      class InlineFixture
        private
        def __native_allocate_inline
        end
        def initialize(delta); end
      end
      InlineFixture.new(1)
    RUBY
    error = assert_raises(Indus::Native::Error) do
      Indus.compile(forged, native: registry)
    end
    assert_includes error.message, "native inline allocation stage replaced"
  end

  def test_subclass_with_unavailable_allocator_still_refuses_new_and_allocate
    Dir.mktmpdir("indus-inline-subclass") do |dir|
      c_path = File.join(dir, "cb.c")
      lib_path = File.join(dir, "cb.dylib")
      File.write(c_path, "static void noop(void) {}\nvoid *cb_ptr(void) { return (void *)&noop; }\n")
      out, status = Open3.capture2e("clang", "-dynamiclib", c_path, "-o", lib_path)
      raise out unless status.success?

      %w[InlineBlocked.new(1) InlineBlocked.allocate].each do |call|
        bindings = registry
        library = Indus::Native::Library.new(lib_path)
        bindings.bind(:cb_ptr, library: library, symbol: "cb_ptr", arguments: [], result: :pointer)
        bindings.imported_class(:InlineBlocked)
        bindings.unavailable_allocator(:blocked_alloc, owner: :InlineBlocked,
          source_function: :blocked_s_alloc, callback_key: :cb_ptr)

        program = SOURCE + "class InlineBlocked < InlineFixture; end\n#{call}\n"
        error = assert_raises(Indus::RequireError) do
          Indus.compile(program, native: bindings)
        end
        assert_includes error.message, "blocked_s_alloc"
      end
    end
  end

  def test_inline_class_seals_registered_helpers_and_refuses_allocate_override
    helper_stage = <<~'RUBY'
      def __native_set_w0(value)
        __native_word_set(:w0, value)
      end
    RUBY
    factory_stage = <<~'RUBY'
      def self.make(v)
        obj = allocate
        obj.__send__(:__native_set_w0, v)
        obj
      end
    RUBY
    init_stage = <<~'RUBY'
      def initialize(v)
        __native_set_w0(v)
      end
    RUBY
    bindings = lambda do
      Indus::Native::Registry.new.tap do |b|
        b.words(:InlineFixture, :w0, :w1)
        b.inline_class(:InlineFixture, allocator: :__native_allocate_inline, stage_source: ALLOCATOR_STAGE,
          helpers: { __native_set_w0: helper_stage },
          factories: { make: factory_stage },
          initializer_source: init_stage)
      end
    end
    base = <<~RUBY
      class InlineFixture
        #{factory_stage}
        def total = __native_word_get(:w0) + __native_word_get(:w1)
        private
        #{ALLOCATOR_STAGE}
        #{init_stage}
        #{helper_stage}
      end
    RUBY
    assert_equal 0, Indus::Metal.run(Indus.compile(base + 'class GoodSub < InlineFixture; end; raise "bad" unless InlineFixture.make(5).total == 25 && GoodSub.make(7).total == 27; 0', native: bindings.call))
    [
      ["class BadSub < InlineFixture; def __native_set_w0(v); end; end; BadSub.make(1)", /overridden in subclass/],
      ["InlineFixture.make(1).__send__(:__native_set_w0, 99)", /cannot be invoked/],
      ["class BadAlias < InlineFixture; alias leak __native_set_w0; end; BadAlias.make(1)", /alias is unsupported/],
      ["class BadAlloc < InlineFixture; def self.allocate; nil; end; end; BadAlloc.make(1)", /allocate override is unsupported/],
      ["class EvilSub < InlineFixture; def self.make(a); a.__send__(:__native_set_w0, 99); a; end; end; EvilSub.make(InlineFixture.new(1))", /cannot be invoked/],
      ["class InlineFixture; def self.make(a); a.__send__(:__native_set_w0, 99); a; end; end; InlineFixture.make(InlineFixture.new(1))", /factory redefined|cannot be invoked/],
      ["class InlineFixture; def initialize(a); a.__send__(:__native_set_w0, 99); end; end; InlineFixture.new(InlineFixture.make(1))", /cannot be invoked|method mutation/],
    ].each do |snippet, pattern|
      error = assert_raises(Indus::Native::Error, snippet) { Indus.compile(base + snippet, native: bindings.call) }
      assert_match pattern, error.message
    end
  end
end
