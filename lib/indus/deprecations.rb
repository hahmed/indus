require_relative "module_hooks"

module Indus
  # A declaration is safe to elaborate without runtime warning machinery only
  # when no supported operation can observe the deprecated binding. Keep the
  # metadata and refuse observation, rather than silently dropping warnings.
  class Deprecations
    OPAQUE = %i[send public_send __send__ eval instance_eval class_eval module_eval class_exec module_exec alias_method define_method define_singleton_method method public_method singleton_method instance_method public_instance_method].freeze
    attr_reader :markers

    def initialize(names)
      @names = names
      @markers = {}
      @deprecated = {}
      @class_declarations = Hash.new(0)
      @module_declarations = Hash.new { |hash, name| hash[name] = [] }
    end

    def run(ast)
      declarations(ast.statements.body)
      return ast if @deprecated.empty?
      validate(ast, [])
      ast
    end

    def key(owner, node) = [owner.to_sym, node.location.start_offset]

    def declarations(nodes)
      (nodes || []).each do |node|
        next unless node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
        owner, = @names.header(node)
        @class_declarations[owner] += 1 if node.is_a?(Prism::ClassNode)
        @module_declarations[owner] << node if node.is_a?(Prism::ModuleNode)
        (node.body&.body || []).each do |statement|
          next unless statement.is_a?(Prism::CallNode) && statement.name == :deprecate_constant
          unless (statement.receiver.nil? || statement.receiver.is_a?(Prism::SelfNode)) && !statement.block && statement.arguments&.arguments&.any?
            raise "deprecate_constant needs standalone literal names on self"
          end
          statement.arguments.arguments.each do |argument|
            unless argument.is_a?(Prism::SymbolNode) || argument.is_a?(Prism::StringNode)
              raise "deprecate_constant needs literal names"
            end
            name = argument.unescaped
            raise "deprecate_constant needs a plain constant name" unless name.match?(/\A[A-Z][A-Za-z0-9_]*\z/)
            full = @names.qualified(owner, name)
            unless @names.known_at?(full, statement.location.start_offset)
              raise "deprecate_constant needs an existing own constant: #{full}"
            end
            raise "deprecation needs a stable constant binding: #{full}" unless @names.stable_binding?(full)
            @deprecated[full] = statement.location.start_offset
          end
          @markers[key(owner, statement)] = true
        end
        declarations(node.body&.body)
      end
    end

    def check(name)
      return unless name
      if @deprecated.any? { |binding, _| name == binding || name.start_with?(binding + "::") }
        raise "deprecated constant access needs runtime warning support: #{name}"
      end
    end

    # Flattened singleton tables cannot yet prove arbitrary extension ancestry.
    def validate_inclusion_clients(classes, extensions)
      return if @deprecated.empty?
      classes.group_by { |node| node.constant_path.name }.each_value do |declarations|
        statements = declarations.flat_map { |node| node.body&.body || [] }
        includes = statements.select do |node|
          node.is_a?(Prism::CallNode) && node.name == :include && node.receiver.nil? &&
            node.arguments&.arguments&.any? { |arg| arg.is_a?(Prism::ConstantReadNode) && extensions.key?(arg.name) }
        end
        next if includes.empty?
        extra_extension = statements.any? { |node| node.is_a?(Prism::CallNode) && node.name == :extend }
        unless declarations.size == 1 && @class_declarations[declarations.first.constant_path.name.to_s] == 1 && !declarations.first.superclass && includes.size == 1 &&
            includes.first.arguments.arguments.size == 1 &&
            extensions.fetch(includes.first.arguments.arguments.first.name).size == 1 && !extra_extension
          raise "deprecation with complex inclusion client unsupported"
        end
        extension = extensions.fetch(includes.first.arguments.arguments.first.name).first
        modules = @module_declarations[extension.name.to_s]
        unless modules.size == 1 && extension.location.start_offset < includes.first.location.start_offset &&
            modules.first.location.start_offset < includes.first.location.start_offset &&
            (modules.first.body&.body || []).all? { |node| node.is_a?(Prism::DefNode) && !node.receiver }
          raise "deprecation needs an earlier closed inclusion module"
        end
      end
    end

    def access(node, scopes)
      if node.is_a?(Prism::ConstantPathNode) && node.parent
        unless node.parent.is_a?(Prism::ConstantReadNode) || node.parent.is_a?(Prism::ConstantPathNode)
          raise "dynamic constant path with deprecation metadata unsupported"
        end
        owner = access(node.parent, scopes)
        parent = @names.read(node.parent, owner) if owner
        name = parent && @names.resolve(node.copy(parent: parent), scopes)
      else
        name = @names.resolve(node, scopes)
      end
      check(name)
      target = name && @names.class_alias(name)
      check(target)
      target || name
    end

    def validate(node, scopes)
      return node.each { validate(_1, scopes) } if node.is_a?(Array)
      return unless node.is_a?(Prism::Node)
      if node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
        owner, outer = @names.header(node)
        check(owner) if @deprecated[owner] && node.location.start_offset > @deprecated[owner]
        @deprecated.each_key { |binding| check(owner) if owner.start_with?(binding + "::") }
        path = node.constant_path
        if path.is_a?(Prism::ConstantPathNode) && path.parent
          parent = access(path.parent, outer)
          check(@names.qualified(parent, path.name)) if parent
        end
        if node.is_a?(Prism::ClassNode) && node.superclass
          check(@names.lookup_at(node.superclass, outer, node.superclass.location.start_offset, owner))
        end
        validate(node.body, [owner, *outer])
        return
      end
      safe_inclusion = ModuleHooks.extensions(node)
      if node.is_a?(Prism::DefNode) && !safe_inclusion && %i[deprecate_constant inherited method_added const_added included extended prepended include extend append_features extend_object].include?(node.name)
        raise "deprecation with overrides or hooks unsupported"
      end
      if node.is_a?(Prism::AliasMethodNode)
        raise "method aliases with deprecation metadata unsupported"
      end
      if node.is_a?(Prism::CallNode)
        if node.name == :deprecate_constant
          unless scopes.first && @markers[key(scopes.first, node)]
            raise "deprecate_constant needs a standalone declaration"
          end
        elsif OPAQUE.include?(node.name)
          raise "opaque metaprogramming with deprecation metadata unsupported: #{node.name}"
        elsif node.name == :const_get
          arguments = node.arguments&.arguments || []
          owner = @names.resolve(node.receiver, scopes)
          name = arguments.first
          unless owner && arguments.size == 1 && !node.block && (name.is_a?(Prism::SymbolNode) || name.is_a?(Prism::StringNode))
            raise "dynamic constant lookup with deprecation metadata unsupported"
          end
          full = name.unescaped.start_with?("::") ? name.unescaped.delete_prefix("::") : @names.qualified(owner, name.unescaped)
          check(full)
          raise "unproven constant lookup with deprecation metadata" unless @names.known_at?(full, node.location.start_offset)
        end
      end
      if node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)
        access(node, scopes)
      end
      node.compact_child_nodes.each { validate(_1, scopes) }
    end
  end
end
