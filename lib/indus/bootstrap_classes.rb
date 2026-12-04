require_relative "namespaces"

module Indus
  # Elaborate finite, standalone class-family loops into ordinary declarations.
  # No user Ruby is executed by the compiler. Captured Strings remain shared roots.
  class BootstrapClasses
    attr_reader :classes

    def initialize
      @classes = {}
      @roots = []
      @declarations = {}
      @sites = {}
      @consumed = []
      @constants = []
    end

    def rewrite(node, &transform)
      return node.map { rewrite(_1, &transform) } if node.is_a?(Array)
      return node unless node.is_a?(Prism::Node)
      replacement = transform.call(node)
      return replacement unless replacement.equal?(node)
      changes = {}
      node.class.instance_method(:initialize).parameters.map(&:last).each do |field|
        next if %i[source node_id location flags].include?(field) || !node.respond_to?(field)
        value = node.public_send(field)
        mapped = rewrite(value, &transform)
        changes[field] = mapped unless mapped.equal?(value) || mapped == value
      end
      changes.empty? ? node : node.copy(**changes)
    end

    def expand(ast)
      @names = Namespaces.new.index(ast)
      body = statements(ast.statements.body)
      return ast if @classes.empty?
      if !(@classes.keys & (@declarations.keys + @constants)).empty? || !(@declarations.keys & @constants).empty?
        raise "class-family constant defined elsewhere"
      end
      rewrite(ast) do |node|
        next node.copy if @consumed.include?(node)
        raise "class-family external singleton mutation unsupported" if node.is_a?(Prism::SingletonClassNode)
        if node.is_a?(Prism::ClassNode) && %i[Array String Class Module].include?(node.constant_path.name)
          raise "class-family bootstrap cannot reopen core metaprogramming classes"
        end
        if node.is_a?(Prism::CallNode) && %i[define_method define_singleton_method class_eval module_eval class_exec module_exec alias_method send public_send __send__].include?(node.name)
          raise "class-family bootstrap cannot prove external metaprogramming"
        end
        if node.is_a?(Prism::DefNode) && %w[Array String Class Module].include?(path(node.receiver))
          raise "class-family bootstrap cannot override core class methods"
        end
        if node.is_a?(Prism::CallNode) && %w[Array String Class Module].include?(path(node.receiver)) && node.name != :new
          raise "class-family bootstrap cannot prove core class mutation"
        end
        if node.is_a?(Prism::DefNode) && (%i[inherited method_added const_added const_set define_method const_get const_defined? constants].include?(node.name) ||
            node.receiver && %i[name to_s inspect superclass new].include?(node.name))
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
        if node.is_a?(Prism::CallNode) && node.name == :freeze
          raise "class-family bootstrap does not support freezing"
        end
        node
      end
      ast = ast.copy(statements: ast.statements.copy(body: @roots + body))
      ast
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

    def statements(nodes, namespace = nil, scopes = [])
      nodes.flat_map do |node|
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
