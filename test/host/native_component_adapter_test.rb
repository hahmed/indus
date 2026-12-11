require "minitest/autorun"
require "prism"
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
