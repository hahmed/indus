require "minitest/autorun"
require_relative "../../lib/indus"

class NativeWordsTest < Minitest::Test
  def registry
    Indus::Native::Registry.new.tap { _1.words(:WordProof, :context) }
  end

  def test_compilation_of_reflective_and_inherited_storage
    source = <<~RUBY
      class WordProof
        def initialize
          raise "native word not zeroed" unless __native_word_get(:context) == 0
          self.__native_word_set(:context, 123)
          @context = "ruby"
        end
        def word = self.__native_word_get(:context)
        def write(name, value) = instance_variable_set(name, value)
      end
      class Child < WordProof
      end
      value = Child.new
      value.write(:@context, "changed")
      GC.start
      raise "word changed" unless value.word == 123
      raise "reflection leaked" unless value.instance_variables == [:@context]
    RUBY
    unit = Indus.compile(source, native: registry)
    klass = unit.lower.classes.fetch(:WordProof)
    assert_equal :int, Indus::Types.ivar_type(:WordProof, klass.native_words.fetch(:context))
    assert_equal :int, Indus::Types.ivar_type(:Child, klass.native_words.fetch(:context))
    Indus::Metal.run(unit)
    assert unit
  end

  def test_nonword_stores_refuse
    ["nil", "true", '"string"', "[]", "1.5"].each do |value|
      error = assert_raises(RuntimeError) do
        Indus.compile("class WordProof; def initialize; __native_word_set(:context, #{value}); end; end; WordProof.new", native: registry)
      end
      assert_match(/native word/, error.message)
    end
  end

  def test_layout_registration_is_validated_and_sealed
    [[:lowercase, :context], [:WordProof], [:WordProof, :x, :x], [:WordProof, "x"]].each do |arguments|
      assert_raises(Indus::Native::Error) { Indus::Native::Registry.new.words(*arguments) }
    end
    bindings = registry
    assert_raises(FrozenError) { bindings.word_layouts[:Other] = [:x] }
    bindings.seal
    assert_raises(Indus::Native::Error) { bindings.words(:Other, :x) }
    assert_raises(Indus::Native::Error) { registry.words(:WordProof, :again) }
  end

  def test_inherited_names_cannot_be_redeclared
    bindings = registry
    bindings.words(:Child, :context)
    assert_raises(RuntimeError) do
      Indus.compile("class WordProof; end; class Child < WordProof; end; Child.new", native: bindings)
    end
  end

  def test_invalid_uses_refuse
    [
      "class WordProof; end; __native_word_get(:context)",
      "class WordProof; def word = __native_word_get(:context, 1); end; WordProof.new.word",
      "class WordProof; def word = __native_word_get(:context) { 1 }; end; WordProof.new.word",
      "class WordProof; def word(name) = __native_word_get(name); end; WordProof.new.word(:context)",
      "class WordProof; end; WordProof.new.__native_word_get(:context)",
      "class Other; end",
    ].each do |source|
      assert_raises(RuntimeError, source) { Indus.compile(source, native: registry) }
    end
    assert_raises(RuntimeError) do
      Indus.compile("class WordProof; def word = __native_word_get(:context); end; WordProof.new.word")
    end
  end

  def test_unregistered_slots_refuse
    error = assert_raises(RuntimeError) do
      Indus.compile("class WordProof; def word = __native_word_get(:missing); end; WordProof.new.word", native: registry)
    end
    assert_match(/unregistered native word/, error.message)
  end
end
