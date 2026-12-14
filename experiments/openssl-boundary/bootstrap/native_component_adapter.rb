# Ruby method-body transport for a sealed native component. No algorithms or public-name dispatch.
# Native slots come from the component's checked Init inventory, not from application calls.
module NativeComponentAdapter
  Method = Struct.new(:name, :slot, :arity, :visibility, :result, keyword_init: true)
  API_KEYS = %i[invoke status error error_class error_has_errors error_count error_item length byte malloc free].freeze
  UNMAPPED_OPERATIONS = {
    instance_variables: 0, instance_variable_get: 1, instance_variable_set: 2, instance_variable_defined?: 1,
    freeze: 0, frozen?: 0, dup: 0, clone: -1,
    method: 1, public_method: 1, singleton_method: 1,
    methods: -1, public_methods: -1, private_methods: -1, protected_methods: -1, singleton_methods: -1,
  }.freeze

  def self.source(root:, word:, api:, methods:, error_classes:, owner_class: nil)
    raise "component API incomplete" unless (API_KEYS - api.keys).empty?
    raise "component keys must be identifiers" unless [root, word, *api.values].all? { _1.is_a?(Symbol) && /\A[a-zA-Z_]\w*\z/.match?(_1.to_s) }
    raise "component exception map empty" if error_classes.empty?
    raise "component exception class invalid" unless error_classes.all? { /\A[A-Z]\w*(?:::[A-Z]\w*)*\z/.match?(_1) }
    raise "duplicate component methods" unless methods.map(&:name).uniq.size == methods.size
    has_copy = methods.any? { _1.result == :copy }
    if has_copy && !(owner_class.is_a?(Symbol) && /\A[A-Z]\w*(?:::[A-Z]\w*)*\z/.match?(owner_class.to_s))
      raise "component copy contract requires qualified owner_class Symbol"
    end
    methods.each do |method|
      valid_name = /\A[a-zA-Z_]\w*[!?=]?\z/.match?(method.name.to_s) || %w[<< == !=].include?(method.name.to_s)
      raise "component method contract invalid" unless valid_name && method.slot.is_a?(Integer) && method.slot >= 0 &&
        (0..2).cover?(method.arity) && %i[public private protected].include?(method.visibility) &&
        %i[self bytes copy unsupported].include?(method.result)
      raise "component copy method must have arity 1" if method.result == :copy && method.arity != 1
    end
    invoke = api.fetch(:invoke)
    clear_scratch = api[:clear_scratch]
    source = +<<~RUBY
      private
      def __native_component_copy_input(address, input)
        i = 0
        while i < input.bytesize
          __st8(address, i, __byte_at(input, i))
          i += 1
        end
      end
      def __native_component_c_string(address)
        raise "native component returned a NULL message" if address == 0
        length = 0
        while __ld8(address, length) != 0
          length += 1
        end
        output = __salloc(length)
        i = 0
        while i < length
          __st8(output, i, __ld8(address, i))
          i += 1
        end
        output
      end
      def __native_component_bytes(root, value)
        raise "native component returned a NULL String" if value == 0
        length = __native_call(#{api.fetch(:length).inspect}, root, value)
        output = __salloc(length)
        i = 0
        while i < length
          __st8(output, i, __native_call(#{api.fetch(:byte).inspect}, root, value, i))
          i += 1
        end
        output
      end
      def __native_component_check(root)
        status = __native_call(#{api.fetch(:status).inspect}, root)
        return if status == 0
        #{clear_scratch ? "begin\n        " : ""}message = __native_component_c_string(__native_call(#{api.fetch(:error).inspect}, root))
        if status != 1
          #{clear_scratch ? "__native_call(#{clear_scratch.inspect}, root)\n          " : ""}__native_fatal_refusal("native component contract refused: " + message)
        end
        kind = __native_component_c_string(__native_call(#{api.fetch(:error_class).inspect}, root))
    RUBY
    error_classes.each_with_index do |klass, index|
      source << "  #{index == 0 ? 'if' : 'elsif'} kind == #{klass.dump}\n    error = #{klass}.new(message)\n"
    end
    source << <<~RUBY
        else
          raise "native component exception class unmapped: " + kind
        end
        if __native_call(#{api.fetch(:error_has_errors).inspect}, root) == 1
          errors = []
          count = __native_call(#{api.fetch(:error_count).inspect}, root)
          i = 0
          while i < count
            item = __native_call(#{api.fetch(:error_item).inspect}, root, i)
            errors << __native_component_bytes(root, item)
            i += 1
          end
          error.instance_variable_set(:@errors, errors)
        end
        raise error
        #{clear_scratch ? "ensure\n          __native_call(#{clear_scratch.inspect}, root)\n        end\n" : ""}      end
    RUBY
    if has_copy
      source << <<~RUBY
        public
        def __native_component_state
          __native_word_get(#{word.inspect})
        end
        def __native_component_copy_from(other)
          initialize_copy(other)
        end
        def dup
          copy = #{owner_class}.allocate
          copy.__native_component_copy_from(self)
          copy
        end
      RUBY
    end
    methods.each do |method|
      arguments = method.arity.times.map { "arg#{_1}" }
      source << "#{method.visibility}\ndef #{method.name}(#{arguments.join(', ')})\n"
      if method.result == :unsupported
        source << "  __native_unavailable(#{'native component copy/frozen transport unproved'.dump})\nend\n"
        next
      end
      if method.result == :copy
        source << "  raise TypeError, #{"wrong argument type (expected #{owner_class})".dump} unless arg0.is_a?(#{owner_class})\n"
        source << "  root = __native_root_address(#{root.inspect})\n  state = __native_word_get(#{word.inspect})\n"
        source << "  other_state = arg0.__native_component_state\n"
        source << "  value = __native_call(#{invoke.inspect}, root, #{method.slot}, state, 0, 0, 0, 0, other_state)\n"
        source << "  __native_component_check(root)\n"
        source << "  __native_call(#{clear_scratch.inspect}, root)\n" if clear_scratch
        source << "  raise #{'native component self return violated'.dump} unless value == state\n  self\nend\n"
        next
      end
      arguments.each do |argument|
        source << "  __native_unavailable(#{'native component String coercion/reentry unproved'.dump}) unless #{argument}.is_a?(String)\n"
        source << "  raise TypeError, #{'no implicit conversion of nil into String'.dump} if __handle(#{argument}) == 0\n"
      end
      source << "  root = __native_root_address(#{root.inspect})\n  state = __native_word_get(#{word.inspect})\n"
      arguments.each_with_index do |argument, index|
        source << "  buffer#{index} = __native_call(#{api.fetch(:malloc).inspect}, #{argument}.bytesize + 1)\n"
        source << "  raise #{'native component input allocation unavailable'.dump} if buffer#{index} == 0\n  begin\n"
        source << "    __native_component_copy_input(buffer#{index}, #{argument})\n"
      end
      values = ["root", method.slot.to_s, "state"]
      2.times { |index| values.concat(index < arguments.size ? ["buffer#{index}", "arg#{index}.bytesize"] : ["0", "0"]) }
      values << "0" # Copy source is unadmitted; ordinary calls carry no other native object.
      source << "  value = __native_call(#{invoke.inspect}, #{values.join(', ')})\n  __native_component_check(root)\n"
      if method.result == :self
        source << "  __native_call(#{clear_scratch.inspect}, root)\n" if clear_scratch
        source << "  raise #{'native component self return violated'.dump} unless value == state\n  self\n"
      elsif clear_scratch
        source << "  begin\n    __native_component_bytes(root, value)\n  ensure\n    __native_call(#{clear_scratch.inspect}, root)\n  end\n"
      else
        source << "  __native_component_bytes(root, value)\n"
      end
      arguments.each_index.reverse_each do |index|
        source << "  ensure\n    __native_call(#{api.fetch(:free).inspect}, buffer#{index})\n  end\n"
      end
      source << "end\n"
    end
    source << "public\n"
    UNMAPPED_OPERATIONS.each do |name, arity|
      next if has_copy && name == :dup
      arguments = arity < 0 ? "*args" : arity.times.map { "arg#{_1}" }.join(', ')
      source << "def #{name}(#{arguments}); __native_unavailable(#{'native component VM reflection/frozen/copy state unmapped'.dump}); end\n"
    end
    source
  end
end
