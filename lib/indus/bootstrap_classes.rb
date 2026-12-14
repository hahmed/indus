require_relative "namespaces"

module Indus
  # Elaborate finite, standalone class-family loops into ordinary declarations.
  # No user Ruby is executed by the compiler. Captured Strings remain shared roots.
  class BootstrapClasses
    attr_reader :classes, :freeze_sites

    METAPROGRAMMING = %i[
      define_method define_singleton_method class_eval module_eval class_exec module_exec
      instance_eval instance_exec alias_method send public_send __send__ const_set remove_const autoload
      __method__ __callee__
    ].freeze

    def initialize(opaque_classes: [], singleton_classes: [], reference_methods: {}, reference_own_methods: {}, prelude_lines: 0)
      @prelude_lines = prelude_lines
      @opaque_classes = opaque_classes
      @singleton_classes = singleton_classes.map(&:to_s)
      @reference_methods = reference_methods
      @reference_own_methods = reference_own_methods
      @classes = {}
      @roots = []
      @declarations = {}
      @sites = {}
      @consumed = []
      @constants = []
      @freeze_sites = []
    end

    def rewrite(node, &transform)
      return node.map { rewrite(_1, &transform) } if node.is_a?(Array)
      return node unless node.is_a?(Prism::Node)
      replacement = transform.call(node)
      return replacement unless replacement.equal?(node)
      changes = nil
      Indus.ast_fields(node.class).each do |field|
        value = node.public_send(field)
        mapped = rewrite(value, &transform)
        (changes ||= {})[field] = mapped unless mapped.equal?(value) || mapped == value
      end
      changes ? node.copy(**changes) : node
    end

    def value_freeze?(node)
      return false if node.block || node.arguments&.arguments&.any?
      receiver = node.receiver
      return true if receiver.is_a?(Prism::StringNode) || receiver.is_a?(Prism::ArrayNode) || receiver.is_a?(Prism::HashNode)
      return true if @names.literal_container?(receiver, node)
      return false unless receiver.is_a?(Prism::CallNode) && receiver.name == :join && !receiver.block &&
        receiver.arguments&.arguments&.size == 1 && receiver.arguments.arguments.first.is_a?(Prism::StringNode)
      array = receiver.receiver
      if array.is_a?(Prism::ParenthesesNode) && array.body.is_a?(Prism::StatementsNode) && array.body.body.size == 1
        array = array.body.body.first
      end
      if array.is_a?(Prism::CallNode) && array.name == :* && !array.block &&
          array.arguments&.arguments&.size == 1 && array.arguments.arguments.first.is_a?(Prism::IntegerNode)
        array = array.receiver
      end
      array.is_a?(Prism::ArrayNode) && array.elements.all? { _1.is_a?(Prism::StringNode) }
    end

    def unproved_operation(node)
      return unless node.is_a?(Prism::Node)
      if node.is_a?(Prism::CallNode)
        return node if METAPROGRAMMING.include?(node.name) && !@names.literal_alias?(node)
        # Variadic block calls need a resolved callee/block ABI. Do not lower
        # an unknown splat as a scalar, even in a currently unused method.
        return node if node.block && node.arguments&.arguments&.any? { _1.is_a?(Prism::SplatNode) }
        owner = @names.namespace_identity(node.receiver) if node.receiver
        return node if node.block && owner && @names.opaque_class?(owner)
      end
      node.compact_child_nodes.each do |child|
        found = unproved_operation(child)
        return found if found
      end
      nil
    end

    def deferred_body(node)
      operation = unproved_operation(node.body) || unproved_operation(node.parameters)
      return node unless operation
      # Defining a method does not run its body or default arguments. Its
      # receiver, however, is a declaration effect and must already be known.
      receiver = node.receiver
      unless receiver.nil? || receiver.is_a?(Prism::SelfNode) || @names.namespace_value?(receiver)
        raise "class-family method declaration receiver is unproved"
      end
      owner = path(operation.receiver)
      classification = owner ? "namespace/reflective receiver #{owner}" : "unresolved receiver"
      message = "class-family unproved operation #{operation.name} (#{classification}) in #{node.name}"
      body = Prism.parse("__compiler_unavailable(#{message.dump})").value.statements
      node.copy(body: body)
    end

    def expand(ast)
      @names = Namespaces.new(opaque_classes: @opaque_classes).index(ast)
      body = statements(ast.statements.body)
      return ast if @classes.empty? && @reference_methods.empty?
      if !(@classes.keys & (@declarations.keys + @constants)).empty? || !(@declarations.keys & @constants).empty?
        raise "class-family constant defined elsewhere"
      end
      # Validate only selected branches, but index the elaborated namespace
      # nodes before inspecting their declarations. Never scan a folded-away
      # compatibility branch as if its declaration effects could execute.
      ast = ast.copy(statements: ast.statements.copy(body: @roots + body))
      @names = Namespaces.new(opaque_classes: @opaque_classes).index(ast)
      replacements = {}.compare_by_identity
      rewrite(ast) do |node|
        next node.copy if @consumed.include?(node)
        # These instance bodies cannot run: native allocations and unbound
        # method extraction are refused by the imported-type boundary.
        next node.copy if node.is_a?(Prism::DefNode) && @names.opaque_instance_method?(node)
        if node.is_a?(Prism::SingletonClassNode) && !@names.opaque_singleton?(node)
          # Registered native receivers may acquire ordinary Ruby singleton bodies.
          # Only class-local self + receiverless declarations; no executable effects,
          # arbitrary object eigenclasses, aliases, or mutation-hook exemption.
          declarations = node.expression.is_a?(Prism::SelfNode) && @singleton_classes.include?(@names.singleton_owner(node)) &&
            (node.body&.body || []).all? { _1.is_a?(Prism::DefNode) && _1.receiver.nil? && !%i[name to_s inspect superclass new].include?(_1.name) }
          raise "class-family external singleton mutation unsupported: #{@names.singleton_owner(node)} (line #{node.location.start_line})" unless declarations
        end
        if (node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)) &&
            %w[Array String Class Module Hash Object BasicObject Kernel TrueClass FalseClass].include?(@names.header(node).first) && node.body&.body&.any?
          raise "class-family bootstrap cannot reopen core metaprogramming classes: #{@names.header(node).first}"
        end
        if node.is_a?(Prism::CallNode) && METAPROGRAMMING.include?(node.name) && !@names.literal_alias?(node)
          raise "class-family bootstrap cannot prove external metaprogramming: #{node.name} (line #{node.location.start_line})"
        end
        if node.is_a?(Prism::ClassNode) && @names.header(node).first == "Regexp" && node.location.start_line > @prelude_lines
          raise "class-family constant predicates cannot coexist with Regexp mutation"
        end
        if node.is_a?(Prism::DefNode) && %w[Array String Class Module Regexp].include?(path(node.receiver))
          raise "class-family bootstrap cannot override core class methods"
        end
        if node.is_a?(Prism::CallNode) && %w[Array String Class Module].include?(path(node.receiver)) && node.name != :new &&
            !(node.name == :method_defined? && !node.block && node.arguments&.arguments&.size == 1 && node.arguments.arguments.first.is_a?(Prism::SymbolNode))
          raise "class-family bootstrap cannot prove core class mutation: #{path(node.receiver)}.#{node.name} (line #{node.location.start_line})"
        end
        if node.is_a?(Prism::DefNode) && (%i[inherited method_added singleton_method_added singleton_method_removed singleton_method_undefined const_added const_set define_method const_get const_defined? constants].include?(node.name) ||
            node.receiver && %i[name to_s inspect superclass new].include?(node.name) && !@names.opaque_constructor?(node))
          raise "class-family bootstrap does not support mutation hooks or overrides"
        end
        if node.is_a?(Prism::ConstantWriteNode) && %i[Array String Class Module].include?(node.name)
          raise "class-family bootstrap cannot replace core constants"
        end
        if node.is_a?(Prism::CallNode) && node.name == :constants
          owner = path(node.receiver)
          if @classes.any? { |name, target| target == owner && node.location.start_offset < @sites.fetch(name) }
            raise "class-family reflection before registration"
          end
        end
        if node.is_a?(Prism::CallNode) && node.name == :freeze && !value_freeze?(node)
          raise "class-family bootstrap does not support freezing namespaces" if !node.receiver || @names.namespace_value?(node.receiver)
          raise "class-family freeze needs no arguments or block" if node.block || node.arguments&.arguments&.any?
          @freeze_sites << node.location.start_offset
        end
        # Validate the declaration above before deferring only execution. A
        # surviving call to the replacement body is bottom-typed and refused;
        # namespace mutation is never allowed to execute behind a snapshot.
        if node.is_a?(Prism::DefNode)
          replacement = deferred_body(node)
          replacements[node] = replacement unless replacement.equal?(node)
          replacement
        else
          node
        end
      end
      body = rewrite(@roots + body) { |node| replacements.fetch(node, node) }
      ast.copy(statements: ast.statements.copy(body: body))
    end

    def resolve(ast)
      return ast if @classes.empty?
      rewrite(ast) do |node|
        if node.is_a?(Prism::DefinedNode) && node.value.is_a?(Prism::CallNode) && %i[const_get const_defined?].include?(node.value.name)
          raise "class-family defined? lookup queries unsupported"
        end
        name = path(node)&.delete_prefix("Object::") if node.is_a?(Prism::ConstantPathNode) || node.is_a?(Prism::ConstantReadNode)
        if node.is_a?(Prism::CallNode) && %i[const_get const_defined?].include?(node.name) && node.receiver
          argument = node.arguments&.arguments&.first
          if argument.is_a?(Prism::StringNode) || argument.is_a?(Prism::SymbolNode)
            owner = path(node.receiver)
            name = owner == "Object" ? argument.unescaped : "#{owner}::#{argument.unescaped}"
          end
        end
        if name && @classes.key?(name)
          if node.is_a?(Prism::CallNode) && (node.arguments.arguments.size != 1 || node.block)
            raise "class-family constant lookup needs one literal argument without a block"
          end
          raise "class-family constant used before registration" if node.location.start_offset < @sites.fetch(name)
          if node.is_a?(Prism::CallNode) && node.name == :const_defined?
            Prism.parse("true").value.statements.body.first
          else
            constant(node, name)
          end
        else
          node
        end
      end
    end

    def path(node)
      case node
      when Prism::ConstantReadNode then node.name.to_s
      when Prism::ConstantPathNode then [path(node.parent), node.name].compact.join("::")
      end
    end

    def constant(node, name)
      Prism::ConstantReadNode.new(node.send(:source), 0, node.location, 0, name.to_sym)
    end

    def literal(node)
      case node
      when Prism::StringNode then node.unescaped
      when Prism::SymbolNode then node.unescaped.to_sym
      when Prism::InterpolatedStringNode
        node.parts.map do |part|
          if part.is_a?(Prism::StringNode)
            part.unescaped
          elsif part.is_a?(Prism::EmbeddedStatementsNode) && part.statements&.body&.size == 1
            value = literal(part.statements.body.first)
            raise "class-family interpolation needs literal Strings" unless value.is_a?(String)
            value
          else
            raise "class-family interpolation needs one literal String expression"
          end
        end.join
      when Prism::CallNode
        if node.name == :tr && node.arguments&.arguments&.size == 2 && !node.block
          receiver = literal(node.receiver)
          arguments = node.arguments.arguments.map { literal(_1) }
          unless receiver.is_a?(String) && arguments.all? { _1.is_a?(String) }
            raise "class-family tr needs literal Strings"
          end
          receiver.tr(*arguments)
        else
          raise "class-family name must be literal"
        end
      else raise "class-family name must be literal"
      end
    end

    def predicate_value(node, scopes)
      return true if node.is_a?(Prism::TrueNode)
      return false if node.is_a?(Prism::FalseNode) || node.is_a?(Prism::NilNode)
      if node.is_a?(Prism::AndNode) || node.is_a?(Prism::OrNode)
        left = predicate_value(node.left, scopes)
        return nil if left.nil?
        return left if node.is_a?(Prism::AndNode) ? !left : left
        return predicate_value(node.right, scopes)
      end
      if node.is_a?(Prism::CallNode) && node.name == :match? && node.receiver.is_a?(Prism::RegularExpressionNode) && !node.block && node.arguments&.arguments&.size == 1
        string = @names.literal_string_at(node.arguments.arguments.first, scopes)
        pattern = node.receiver
        if string&.ascii_only? && pattern.unescaped.ascii_only? && !pattern.extended? && !pattern.multi_line?
          return Regexp.new(pattern.unescaped, pattern.ignore_case? ? Regexp::IGNORECASE : 0).match?(string)
        end
      end
      if node.is_a?(Prism::CallNode) && node.name == :=~ && !node.block && node.arguments&.arguments&.size == 1
        pattern = node.arguments.arguments.first
        string = @names.literal_string_at(node.receiver, scopes, frozen: true)
        if pattern.is_a?(Prism::RegularExpressionNode) && string&.ascii_only? && pattern.unescaped.ascii_only? &&
            !pattern.extended? && !pattern.multi_line?
          return Regexp.new(pattern.unescaped, pattern.ignore_case? ? Regexp::IGNORECASE : 0).match?(string)
        end
      end
      if node.is_a?(Prism::CallNode) && node.name == :! && !node.block && !node.arguments &&
          node.receiver.is_a?(Prism::CallNode) && %i[start_with? include? match?].include?(node.receiver.name)
        value = predicate_value(node.receiver, scopes)
        return !value unless value.nil? # these predicates return Boolean, whose core dispatch is sealed below
      end
      if node.is_a?(Prism::CallNode) && %i[include? start_with?].include?(node.name) && !node.block &&
          node.arguments&.arguments&.size == 1
        string = @names.literal_string_at(node.receiver, scopes, frozen: true)
        key = node.arguments.arguments.first
        if string && key.is_a?(Prism::StringNode)
          return node.name == :include? ? string.include?(key.unescaped) : string.start_with?(key.unescaped)
        end
      end
      return @names.defined_value(node.value, scopes) if node.is_a?(Prism::DefinedNode)
      if node.is_a?(Prism::CallNode) && node.name == :const_defined? && !node.block &&
          node.arguments&.arguments&.size == 1
        key = node.arguments.arguments.first
        if (key.is_a?(Prism::SymbolNode) || key.is_a?(Prism::StringNode)) && /\A[A-Z]\w*\z/.match?(key.unescaped)
          owner = @names.lookup_at(node.receiver, scopes, node.location.start_offset)
          return @names.constant_present_at?(owner, key.unescaped, node.location.start_offset) if owner
        end
      end
      if node.is_a?(Prism::CallNode) && node.name == :method_defined? && !node.block &&
          (args = node.arguments&.arguments) && (1..2).cover?(args.size) && args[0].is_a?(Prism::SymbolNode) &&
          (args.size == 1 || args[1].is_a?(Prism::TrueNode) || args[1].is_a?(Prism::FalseNode))
        owner = @names.lookup_at(node.receiver, scopes, node.location.start_offset)
        table = args.size == 2 && args[1].is_a?(Prism::FalseNode) ? @reference_own_methods : @reference_methods
        methods = owner && table[owner.to_sym]
        return methods.include?(args[0].unescaped.to_sym) if methods
      end
      nil
    end

    def matching_predicate?(node)
      node.is_a?(Prism::Node) && (node.is_a?(Prism::CallNode) && node.name == :=~ ||
        node.compact_child_nodes.any? { matching_predicate?(_1) })
    end

    def statements(nodes, namespace = nil, scopes = [])
      nodes.flat_map do |node|
        if node.is_a?(Prism::IfNode) || node.is_a?(Prism::UnlessNode)
          value = predicate_value(node.predicate, scopes)
          unless value.nil?
            value = !value if node.is_a?(Prism::UnlessNode)
            alternative = node.is_a?(Prism::UnlessNode) ? node.else_clause : node.subsequent
            selected = value ? node.statements&.body || [] : alternative.is_a?(Prism::ElseNode) ? alternative.statements&.body || [] : [alternative].compact
            effects = if matching_predicate?(node.predicate)
              # =~ updates match globals even when its truth value is known.
              # Keep an empty runtime conditional at the declaration position.
              [node.is_a?(Prism::UnlessNode) ? node.copy(statements: nil, else_clause: nil) :
                node.copy(statements: nil, subsequent: nil)]
            else
              []
            end
            next effects + statements(selected, namespace, scopes)
          end
        end
        if node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
          name, outer = @names.header(node)
          @declarations[name] = node
          next [node.body ? node.copy(body: node.body.copy(body: statements(node.body.body, name, [name, *outer]))) : node]
        end
        @constants << [namespace, node.name].compact.join("::") if node.is_a?(Prism::ConstantWriteNode)
        expanded = family(node, namespace, scopes)
        expanded || [node]
      end
    end

    def method_definition(node, capture, singleton: false)
      unless node.is_a?(Prism::CallNode) && node.name == :define_method && node.receiver.nil?
        raise "class-family body supports only define_method"
      end
      args = node.arguments&.arguments || []
      name = literal(args.first).to_s
      if singleton && %w[name to_s inspect superclass new const_get const_set const_defined? constants].include?(name)
        raise "class-family singleton intrinsic overrides unsupported"
      end
      closure = node.block || args[1]
      unless closure.is_a?(Prism::BlockNode) || closure.is_a?(Prism::LambdaNode)
        raise "class-family define_method needs a literal block or lambda"
      end
      raise "class-family define_method arity" unless args.size == (node.block ? 1 : 2)
      parameters = closure.parameters
      raise "class-family method block locals unsupported" if parameters&.locals&.any?
      ps = parameters&.parameters
      rewrite([ps, closure.body]) do |part|
        raise "nested class-family method definitions unsupported" if part.is_a?(Prism::DefNode)
        raise "class-family implicit super unsupported" if part.is_a?(Prism::ForwardingSuperNode)
        if part.is_a?(Prism::ConstantReadNode) || part.is_a?(Prism::ConstantPathNode)
          raise "class-family method lexical constants unsupported"
        end
        part
      end
      shadowed = ((ps&.requireds || []) + (ps&.optionals || []) + (ps&.posts || []) + (ps&.keywords || []) + [ps&.rest, ps&.keyword_rest, ps&.block].compact).filter_map { _1.name if _1.respond_to?(:name) }
      body = rewrite(closure.body) do |part|
        if part.class.name.include?("LocalVariable") && part.class.name.end_with?("WriteNode") && part.name == capture[0]
          raise "class-family captured variable mutation unsupported"
        end
        if (part.is_a?(Prism::BlockNode) || part.is_a?(Prism::LambdaNode)) && part.locals.include?(capture[0])
          next part.copy # a nested parameter/local shadows the table binding
        end
        if part.is_a?(Prism::LocalVariableReadNode) && part.name == capture[0] && !shadowed.include?(part.name)
          Prism::GlobalVariableReadNode.new(part.send(:source), 0, part.location, 0, capture[1])
        else
          part
        end
      end
      definition = Prism.parse("def placeholder; end").value.statements.body.first
      definition.copy(name: name.to_sym, parameters: ps, body: body, locals: closure.locals,
        receiver: singleton ? Prism::SelfNode.new(node.send(:source), 0, node.location, 0) : nil)
    end

    def family(node, namespace, scopes)
      return unless node.is_a?(Prism::CallNode) && node.name == :each && node.receiver.is_a?(Prism::ArrayNode) && node.block.is_a?(Prism::BlockNode)
      contents = node.block.body&.body || []
      allocation = contents.first
      registration = contents.last
      return unless allocation.is_a?(Prism::LocalVariableWriteNode) && (factory = allocation.value).is_a?(Prism::CallNode) && factory.name == :new && path(factory.receiver) == "Class"
      return unless registration.is_a?(Prism::CallNode) && registration.name == :const_set
      params = node.block.parameters
      ps = params&.parameters
      unless params.is_a?(Prism::BlockParametersNode) && params.locals.empty? && ps && ps.requireds.size == 1 && ps.optionals.empty? && !ps.rest && ps.posts.empty? && ps.keywords.empty? && !ps.keyword_rest && !ps.block && !node.arguments
        raise "class-family loop needs one plain parameter"
      end
      variable = ps.requireds.first.name
      raise "class-family local aliases collide" if variable == allocation.name
      raise "class-family cannot overwrite an outer local" unless node.block.locals.include?(allocation.name)
      target = registration.receiver.nil? || registration.receiver.is_a?(Prism::SelfNode) ? namespace : @names.lookup_at(registration.receiver, scopes, node.location.start_offset)
      raise "class-family target must be a declared namespace" unless @declarations.key?(target)
      if target == "Object"
        raise "class-family nested namespace resolution is not supported yet"
      end
      args = registration.arguments&.arguments || []
      unless args.size == 2 && args.last.is_a?(Prism::LocalVariableReadNode) && args.last.name == allocation.name && !registration.block
        raise "class-family registration must name its new class"
      end
      superclass = (factory.arguments&.arguments || [])
      raise "class-family needs one declared superclass" unless superclass.size == 1
      base = superclass.first.is_a?(Prism::SelfNode) ? namespace : @names.lookup_at(superclass.first, scopes, node.location.start_offset)
      raise "class-family superclass must be a declared class" unless @declarations[base].is_a?(Prism::ClassNode)
      if (Namespaces::CORE_CLASSES - %w[Object BasicObject]).include?(base)
        raise "class-family native value superclasses unsupported"
      end
      raise "class-family factory block parameters unsupported" if factory.block && (!factory.block.is_a?(Prism::BlockNode) || factory.block.parameters)
      singleton_body = []
      if contents.size == 4
        proxy, evaluation = contents[1..2]
        eigenclass = proxy.value if proxy.is_a?(Prism::LocalVariableWriteNode)
        if eigenclass.is_a?(Prism::ParenthesesNode) && eigenclass.body.is_a?(Prism::StatementsNode) && eigenclass.body.body.size == 1
          eigenclass = eigenclass.body.body.first
        end
        unless eigenclass.is_a?(Prism::SingletonClassNode) && eigenclass.expression.is_a?(Prism::LocalVariableReadNode) &&
            eigenclass.expression.name == allocation.name && eigenclass.body&.body&.size == 1 && eigenclass.body.body.first.is_a?(Prism::SelfNode) &&
            evaluation.is_a?(Prism::CallNode) && evaluation.name == :class_eval && evaluation.receiver.is_a?(Prism::LocalVariableReadNode) &&
            evaluation.receiver.name == proxy.name && !evaluation.arguments && evaluation.block.is_a?(Prism::BlockNode) && !evaluation.block.parameters
          raise "class-family singleton definitions need a literal eigenclass block"
        end
        if [variable, allocation.name].include?(proxy.name) || !node.block.locals.include?(proxy.name)
          raise "class-family singleton alias must be a fresh local"
        end
        singleton_body = evaluation.block.body&.body || []
      elsif contents.size != 2
        raise "class-family extra statements unsupported"
      end
      @consumed << node
      node.receiver.elements.map do |element|
        literal(element)
        name_node = rewrite(args.first) { |part| part.is_a?(Prism::LocalVariableReadNode) && part.name == variable ? element : part }
        name = literal(name_node).to_s
        raise "invalid class-family constant name" unless /\A[A-Z][A-Za-z0-9_]*\z/.match?(name)
        full = "#{target}::#{name}"
        raise "duplicate class-family constant" if @classes.key?(full) || @declarations.key?(full)
        @classes[full] = target
        @sites[full] = node.location.start_offset
        root = :"__bootstrap_capture_#{@roots.size}"
        @roots << Prism::GlobalVariableWriteNode.new(element.send(:source), 0, element.location, 0, root, element.location, element, element.location)
        methods = (factory.block&.body&.body || []).map { method_definition(_1, [variable, root]) }
        methods += singleton_body.map { method_definition(_1, [variable, root], singleton: true) }
        body = Prism::StatementsNode.new(node.send(:source), 0, node.location, 0, methods)
        Prism::ClassNode.new(node.send(:source), 0, node.location, 0, [], node.location, constant(node, full), node.location,
          constant(node, base), body, node.location, full.to_sym)
      end
    end
  end
end
