require "minitest/autorun"
require "prism"
require "tmpdir"
require "open3"
require "rbconfig"
require_relative "../../experiments/openssl-boundary/bootstrap/native_component_adapter"

class NativeComponentAdapterTest < Minitest::Test
  def api
    NativeComponentAdapter::API_KEYS.to_h { |key| [key, :"component_#{key}"] }
  end

  def methods
    [
      NativeComponentAdapter::Method.new(name: :initialize, slot: 0, arity: 2, visibility: :private, result: :self),
      NativeComponentAdapter::Method.new(name: :initialize_copy, slot: 1, arity: 1, visibility: :private, result: :unsupported),
      NativeComponentAdapter::Method.new(name: :feed, slot: 2, arity: 1, visibility: :public, result: :self),
      NativeComponentAdapter::Method.new(name: :result, slot: 3, arity: 0, visibility: :public, result: :bytes),
    ]
  end

  def source
    NativeComponentAdapter.source(root: :component, word: :state, api: api, methods: methods, error_classes: %w[RuntimeError])
  end

  def test_transport_source_is_valid_ruby_with_checked_fixed_arity_native_calls
    parsed = Prism.parse("class ComponentFixture\n#{source}\nend")
    assert_empty parsed.errors
    assert_includes source, "__native_call(:component_invoke, root, 0, state, buffer0, arg0.bytesize, buffer1, arg1.bytesize, 0)"
    assert_includes source, "__native_call(:component_invoke, root, 3, state, 0, 0, 0, 0, 0)"
    assert_includes source, "__native_root_address(:component)"
    assert_includes source, "__native_word_get(:state)"
  end

  def test_input_buffers_have_nested_cleanup_and_status_is_checked_before_result_copy
    assert_operator source.index("begin\n    __native_component_copy_input(buffer0"), :<, source.index("buffer1 =")
    assert_includes source, "ensure\n    __native_call(:component_free, buffer1)"
    assert_includes source, "ensure\n    __native_call(:component_free, buffer0)"
    result = source[/def result\(\).*?^end/m]
    assert_operator result.index("__native_component_check(root)"), :<, result.index("__native_component_bytes(root, value)")
    assert_includes source, "error.instance_variable_set(:@errors, errors)"
  end

  def test_unmapped_vm_state_is_refused_not_reported_as_empty_false_or_copied
    %w[instance_variables instance_variable_get freeze frozen? dup clone].each do |name|
      assert_match(/def #{Regexp.escape(name)}\([^\n]*\); __native_unavailable\(/, source)
    end
    assert_includes source, "native component copy/frozen transport unproved"
    refute_includes source, "EVP_"
    refute_includes source, "hexdigest"
  end

  def test_copy_and_scratch_cleanup_transport_is_valid_ruby
    copy_methods = methods.map { |m| m.name == :initialize_copy ? NativeComponentAdapter::Method.new(name: :initialize_copy, slot: 1, arity: 1, visibility: :private, result: :copy) : m }
    copy_api = api.merge(clear_scratch: :component_clear_scratch)
    copy_source = NativeComponentAdapter.source(root: :component, word: :state, api: copy_api, methods: copy_methods,
      owner_class: :ComponentFixture, error_classes: %w[RuntimeError])
    parsed = Prism.parse("class ComponentFixture\n#{copy_source}\nend")
    assert_empty parsed.errors
    assert_includes copy_source, "copy = ComponentFixture.allocate"
    assert_includes copy_source, "__native_call(:component_invoke, root, 1, state, 0, 0, 0, 0, other_state)"
    assert_includes copy_source, "__native_call(:component_clear_scratch, root)"
    assert_match(/def clone\([^\n]*\); __native_unavailable\(/, copy_source)
    refute_match(/def dup\([^\n]*\); __native_unavailable\(/, copy_source)
  end

  def test_status2_emits_uncatchable_native_fatal_refusal_not_catchable_raise
    assert_includes source, '__native_fatal_refusal("native component contract refused: " + message)'
    refute_includes source, 'raise "native component contract refused: "'
    clear_source = NativeComponentAdapter.source(root: :component, word: :state,
      api: api.merge(clear_scratch: :component_clear_scratch), methods: methods, error_classes: %w[RuntimeError])
    check = clear_source[/def __native_component_check\(root\).*?^      end/m]
    assert_operator check.index("__native_call(:component_clear_scratch, root)"), :<, check.index("__native_fatal_refusal(")
  end

  def test_status2_refusal_is_uncatchable_by_rescue_exception_with_balanced_cleanup
    Dir.mktmpdir("indus-status2-fatal") do |dir|
      c_path = File.join(dir, "status2_fixture.c")
      lib_path = File.join(dir, "status2_fixture.dylib")
      File.write(c_path, <<~'C')
        #include <stddef.h>
        #include <stdint.h>
        #include <stdio.h>
        #include <stdlib.h>
        struct fixture_root { int live; int scratch_clears; int status; };
        void *fx_open(void) { return calloc(1, sizeof(struct fixture_root)); }
        void fx_close(void *p) {
          struct fixture_root *r = p;
          if (!r) return;
          int released = r->live;
          r->live = 0;
          fprintf(stderr, "status2-fixture: released=%d live=%d scratch_clears=%d\n", released, r->live, r->scratch_clears);
          free(r);
        }
        void *fx_alloc(void *p) { struct fixture_root *r = p; r->status = 0; r->live++; return (void *)(uintptr_t)r->live; }
        void *fx_invoke(void *p, size_t slot, void *self, const char *p0, size_t n0, const char *p1, size_t n1, void *other) {
          (void)slot; (void)self; (void)p0; (void)n0; (void)p1; (void)n1; (void)other;
          struct fixture_root *r = p; r->status = 2; return NULL;
        }
        size_t fx_status(void *p) { return (size_t)((struct fixture_root *)p)->status; }
        const char *fx_error(void *p) { (void)p; return "unsupported fixture input"; }
        const char *fx_error_class(void *p) { (void)p; return "RuntimeError"; }
        size_t fx_zero1(void *p) { (void)p; return 0; }
        void *fx_null2(void *p, size_t i) { (void)p; (void)i; return NULL; }
        size_t fx_zero2(void *p, void *v) { (void)p; (void)v; return 0; }
        size_t fx_zero3(void *p, void *v, size_t i) { (void)p; (void)v; (void)i; return 0; }
        void fx_clear_scratch(void *p) { ((struct fixture_root *)p)->scratch_clears++; }
      C
      flags = RUBY_PLATFORM.include?("darwin") ? ["-dynamiclib"] : ["-shared", "-fPIC"]
      out_cc, st_cc = Open3.capture2e("clang", *flags, c_path, "-o", lib_path)
      raise out_cc unless st_cc.success?

      runner = File.join(dir, "run.rb")
      compiler = File.expand_path("../../lib/indus", __dir__)
      adapter = File.expand_path("../../experiments/openssl-boundary/bootstrap/native_component_adapter", __dir__)
      File.write(runner, <<~RUBY)
        require #{compiler.inspect}
        require #{adapter.inspect}
        lib = Indus::Native::Library.new(ARGV.fetch(0))
        libc = Indus::Native::Library.new("/usr/lib/libSystem.B.dylib")
        reg = Indus::Native::Registry.new
        {
          open: ["fx_open", [], :pointer], close: ["fx_close", [:pointer], :void],
          allocate: ["fx_alloc", [:pointer], :pointer], clear_scratch: ["fx_clear_scratch", [:pointer], :void],
          invoke: ["fx_invoke", [:pointer, :size_t, :pointer, :pointer, :size_t, :pointer, :size_t, :pointer], :pointer],
          status: ["fx_status", [:pointer], :size_t], error: ["fx_error", [:pointer], :pointer],
          error_class: ["fx_error_class", [:pointer], :pointer], error_has_errors: ["fx_zero1", [:pointer], :size_t],
          error_count: ["fx_zero1", [:pointer], :size_t], error_item: ["fx_null2", [:pointer, :size_t], :pointer],
          length: ["fx_zero2", [:pointer, :pointer], :size_t], byte: ["fx_zero3", [:pointer, :pointer, :size_t], :size_t],
        }.each { |k, (s, a, r)| reg.bind(:"fx_\#{k}", library: lib, symbol: s, arguments: a, result: r) }
        reg.bind(:fx_malloc, library: libc, symbol: "malloc", arguments: [:size_t], result: :pointer)
        reg.bind(:fx_free, library: libc, symbol: "free", arguments: [:pointer], result: :void)
        reg.root(:fx, allocate: :fx_open, release: :fx_close)
        reg.words(:Status2Fixture, :state)
        reg.arena_class(:Status2Fixture, root: :fx, allocate: :fx_allocate, word: :state, check: :__native_component_check)
        api = (NativeComponentAdapter::API_KEYS + [:clear_scratch]).to_h { |k| [k, :"fx_\#{k}"] }
        ms = [NativeComponentAdapter::Method.new(name: :initialize, slot: 0, arity: 2, visibility: :private, result: :self)]
        body = NativeComponentAdapter.source(root: :fx, word: :state, api: api, methods: ms, error_classes: %w[RuntimeError])
        program = <<~SRC
          class Status2Fixture
            private
            \#{reg.arena_stage_source(:Status2Fixture)}
            \#{body}
          end
          begin
            Status2Fixture.new("Jefe", "SHA1\\0")
            puts "UNEXPECTED_NO_ERROR"
          rescue Exception => e
            puts "UNEXPECTED_RESCUED"
          end
        SRC
        Indus::Metal.run(Indus.compile(program, native: reg))
      RUBY

      [{}, { "INDUS_HEAP_MB" => "2" }].each do |env|
        out, err, status = Open3.capture3(env, "timeout", "-k", "2", "40", RbConfig.ruby, runner, lib_path)
        refute status.success?, "status==2 refusal must exit non-zero (#{env.inspect})"
        assert_equal "", out, "rescue Exception must not catch status==2 refusal (#{env.inspect})"
        assert_includes err, "native component contract refused: unsupported fixture input"
        assert_includes err, "status2-fixture: released=1 live=0 scratch_clears=1"
      end
    end
  end

  def test_incomplete_or_invalid_descriptor_is_rejected
    assert_raises(RuntimeError) do
      NativeComponentAdapter.source(root: :component, word: :state, api: {}, methods: methods, error_classes: %w[RuntimeError])
    end
    bad = methods
    bad[0].arity = 3
    assert_raises(RuntimeError) do
      NativeComponentAdapter.source(root: :component, word: :state, api: api, methods: bad, error_classes: %w[RuntimeError])
    end
  end
end
