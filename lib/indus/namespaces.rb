module Indus
  NON_CHILD_AST_FIELDS = {
    source: true, node_id: true, location: true, flags: true,
    name: true, depth: true, unescaped: true, binary_operator: true,
  }.freeze
  AST_FIELDS = Hash.new do |cache, klass|
    cache[klass] = klass.instance_method(:initialize).parameters.map(&:last).select do |field|
      !NON_CHILD_AST_FIELDS[field] && !field.to_s.end_with?("_loc") && klass.method_defined?(field)
    end.freeze
  end

  def self.ast_fields(klass) = AST_FIELDS[klass]

  # Canonical names are registry identities. Lexical scopes remain a separate
  # stack: opening A::B does not implicitly open A for unqualified lookup.
  class Namespaces
    CORE_CLASSES = %w[Object BasicObject Class Module String Array Hash Integer Float Symbol TrueClass FalseClass NilClass Proc Range Struct Data File IO Encoding Time].freeze
    CORE_MODULES = %w[Kernel Enumerable Comparable Math Process GC Errno].freeze
    INTRINSICS = %i[name to_s inspect class new superclass const_get const_defined? constants].freeze

    def initialize(opaque_classes: [], managed_constants: [])
      @opaque_classes = opaque_classes.map(&:to_s).freeze
      @opaque_constructor_defs = {}.compare_by_identity
      @opaque_singletons = {}.compare_by_identity
      @singleton_owners = {}.compare_by_identity
      @opaque_instance_defs = {}.compare_by_identity
      @literal_aliases = {}.compare_by_identity
      @node_scopes = {}.compare_by_identity
      @node_blocks = {}.compare_by_identity
      @write_nodes = {}
      @entries = CORE_CLASSES.to_h { [_1, :class] }.merge(CORE_MODULES.to_h { [_1, :module] })
      @headers = {}.compare_by_identity
      @parents = {}
      @super_cache = {}
      @aliases = {}
      @writes = Hash.new(0)
      @conditional = {}
      @declared_at = {}
      @unconditional_declared_at = @entries.to_h { |name, _| [name, 0] }
      managed_constants.each do |constant|
        name = constant.slot.to_s
        @entries[name] = :value
        @conditional[name] = true # runtime publication, never a compile-time presence proof
        @writes[name] = 1
      end
    end

    def opaque_class?(name) = @opaque_classes.include?(name.to_s)
    def opaque_constructor?(node) = @opaque_constructor_defs.key?(node)
    def opaque_singleton?(node) = @opaque_singletons.key?(node)
    def singleton_owner(node) = @singleton_owners[node]
    def opaque_instance_method?(node) = @opaque_instance_defs.key?(node)
    def literal_alias?(node) = @literal_aliases.key?(node)

    def namespace_identity(node)
      name = resolve(node, @node_scopes[node] || [])
      name = class_alias(name) || name if name
      name if %i[class module].include?(@entries[name])
    end

    def namespace_value?(node) = !namespace_identity(node).nil?

    def literal_string_at(node, scopes, frozen: false)
      return node.unescaped if node.is_a?(Prism::StringNode)
      name = lookup_at(node, scopes, node.location.start_offset)
      value, _, position = @aliases[name]
      frozen_literal = value.is_a?(Prism::CallNode) && value.name == :freeze && !value.block &&
        !value.arguments && value.receiver.is_a?(Prism::StringNode)
      value = value.receiver if frozen_literal
      value.unescaped if value.is_a?(Prism::StringNode) && (!frozen || frozen_literal) &&
        stable_binding?(name) && position < node.location.start_offset
    end

    def literal_container?(node, use)
      name = resolve(node, @node_scopes[node] || [])
      initializer = @aliases[name]&.first
      assignment = @write_nodes[name]
      dominated = assignment && @node_blocks[assignment].equal?(@node_blocks[use]) && assignment.location.start_offset < use.location.start_offset
      assignment && assignment.location.start_offset < use.location.start_offset && @writes[name] == 1 && (stable_binding?(name) || dominated) &&
        (initializer.is_a?(Prism::HashNode) || initializer.is_a?(Prism::ArrayNode))
    end

    def intrinsic_override?(owner, name)
      INTRINSICS.include?(name) && !(name == :new && @opaque_classes.include?(owner))
    end

    def index(ast)
      collect(ast.statements.body, [])
      self
    end

    def run(ast)
      index(ast)
      normalize(ast)
    end

    def normalize(ast) = visit(ast, [])

    def header(node) = @headers.fetch(node)
    def defined_value(node, scopes)
      return true if definitely_defined_at?(node, scopes)
      return nil unless node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)
      name = resolve(node, scopes)
      position = @declared_at[name]
      false if position && position > node.location.start_offset && %i[class module].include?(@entries[name])
    end

    def definitely_defined_at?(node, scopes)
      return false unless node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)
      name = resolve(node, scopes)
      position = @unconditional_declared_at[name]
      position && position <= node.location.start_offset && stable_binding?(name)
    end

    # Presence differs from stable value identity: a later assignment does not
    # remove a constant. Only prove a positive own-constant lookup here.
    def constant_present_at?(owner, key, position)
      name = qualified(owner, key)
      declared = @unconditional_declared_at[name]
      true if declared && declared < position
    end

    def known_at?(name, position) = @entries.key?(name) && @declared_at.fetch(name, 0) <= position
    def stable_binding?(name) = @writes[name] <= 1 && !@conditional[name]

    def lookup_at(node, scopes, position, exclude = nil)
      entries = @entries
      @entries = entries.reject { |name, _| @declared_at.fetch(name, 0) > position }
      resolve(node, scopes, exclude)
    ensure
      @entries = entries
    end

    def qualified(scope, name)
      scope && scope != "Object" ? "#{scope}::#{name}" : name.to_s
    end

    def spelling(node)
      case node
      when Prism::ConstantReadNode then node.name.to_s
      when Prism::ConstantPathNode then [spelling(node.parent), node.name].compact.join("::")
      end
    end

    def declaration(node, scopes)
      path = node.constant_path
      return path.name.to_s if path.name.to_s.include?("::") # an elaborated family member
      if path.is_a?(Prism::ConstantReadNode)
        qualified(scopes.first, path.name)
      elsif path.parent.nil?
        path.name.to_s
      else
        parent = resolve(path.parent, scopes)
        raise "namespace header needs a declared parent: #{path.slice}" unless parent
        qualified(parent, path.name)
      end
    end

    def collect(nodes, scopes, unconditional = true, singleton_owner = nil)
      (nodes || []).each do |node|
        @node_scopes[node] = scopes
        @node_blocks[node] = nodes
        case node
        when Prism::ClassNode, Prism::ModuleNode
          name = declaration(node, scopes)
          if @entries[name] == :value
            raise "namespace declaration replaces a scalar constant: #{name}"
          end
          kind = node.is_a?(Prism::ClassNode) ? :class : :module
          if @entries[name] && @entries[name] != kind
            raise "namespace declaration changes class/module kind: #{name}"
          end
          @entries[name] = kind
          @headers[node] = [name, scopes]
          @declared_at[name] ||= node.location.start_offset
          @unconditional_declared_at[name] ||= node.location.start_offset if unconditional
          @parents[name] ||= [node.superclass, scopes] if node.is_a?(Prism::ClassNode) && node.superclass
          collect(node.body&.body, [name, *scopes], unconditional)
        when Prism::ConstantWriteNode
          name = qualified(scopes.first, node.name)
          if %i[class module].include?(@entries[name])
            raise "constant assignment replaces a class or module: #{name}"
          end
          @entries[name] = :value
          @unconditional_declared_at[name] ||= node.location.start_offset if unconditional
          @declared_at[name] ||= node.location.start_offset
          @writes[name] += 1
          @write_nodes[name] = node
          @conditional[name] = true unless unconditional
          @aliases[name] = [node.value, scopes, node.location.start_offset]
        when Prism::SingletonClassNode
          owner = node.expression.is_a?(Prism::SelfNode) ? scopes.first : resolve(node.expression, scopes)
          if owner&.include?("::") && (node.body&.body || []).grep(Prism::DefNode).any? { intrinsic_override?(owner, _1.name) }
            raise "qualified class intrinsic overrides unsupported: #{owner}"
          end
          @singleton_owners[node] = owner
          members = node.body&.body || []
          @opaque_singletons[node] = true if @opaque_classes.include?(owner) && members.all? do |member|
            member.is_a?(Prism::DefNode) || member.is_a?(Prism::AliasMethodNode) &&
              [member.new_name, member.old_name].all? { |arg| arg.is_a?(Prism::SymbolNode) && !(%w[inherited method_added singleton_method_added const_added] + INTRINSICS.map(&:to_s)).include?(arg.unescaped) } ||
              member.is_a?(Prism::CallNode) && member.receiver.nil? && !member.block && member.name == :private &&
                member.arguments&.arguments&.any? && member.arguments.arguments.all? { _1.is_a?(Prism::SymbolNode) }
          end
          members.grep(Prism::DefNode).each do |definition|
            @opaque_constructor_defs[definition] = true if definition.name == :new && @opaque_classes.include?(owner)
          end
          collect(node.body&.body, scopes, unconditional, owner || :unknown)
        when Prism::DefNode
          if node.receiver.nil? && !singleton_owner && @opaque_classes.include?(scopes.first)
            @opaque_instance_defs[node] = true
          end
          owner = node.receiver.is_a?(Prism::SelfNode) ? scopes.first : resolve(node.receiver, scopes)
          @opaque_constructor_defs[node] = true if node.name == :new && @opaque_classes.include?(owner)
          if owner&.include?("::") && intrinsic_override?(owner, node.name)
            raise "qualified class intrinsic overrides unsupported: #{owner}"
          end
        else
          alias_call = node.is_a?(Prism::CallNode) && node.name == :alias_method && node.receiver.nil? && !node.block
          if (alias_call || node.is_a?(Prism::AliasMethodNode)) && !singleton_owner && scopes.first &&
              !%w[Object BasicObject Kernel Array String Class Module Symbol Integer Float Hash].include?(scopes.first)
            arguments = node.is_a?(Prism::AliasMethodNode) ? [node.new_name, node.old_name] : node.arguments&.arguments || []
            observers = %w[inherited method_added singleton_method_added const_added deprecate_constant warn const_set define_method const_get const_defined? constants name to_s inspect superclass new]
            if arguments.size == 2 && arguments.all? { |arg| (arg.is_a?(Prism::SymbolNode) || arg.is_a?(Prism::StringNode)) && !observers.include?(arg.unescaped) }
              @literal_aliases[node] = true
            end
          end
          straight = node.is_a?(Prism::StatementsNode)
          collect(node.compact_child_nodes, scopes, unconditional && straight, singleton_owner) unless node.is_a?(Prism::DefNode)
        end
      end
    end

    def superclass(name)
      return @super_cache[name] if @super_cache.key?(name)
      @super_cache[name] = nil
      header = @parents[name]
      if header
        parent = lookup_at(header[0], header[1], header[0].location.start_offset, name)
        @super_cache[name] = class_alias(parent) || parent if parent
      end
    end

    def resolve(node, scopes, exclude = nil)
      case node
      when Prism::ConstantReadNode
        name = node.name.to_s
        return name if name.include?("::") && @entries.key?(name) && name != exclude
        scopes.each do |scope|
          candidate = qualified(scope, name)
          return candidate if candidate != exclude && @entries.key?(candidate)
        end
        ancestor = scopes.first
        seen = {}
        while ancestor && !seen[ancestor]
          seen[ancestor] = true
          ancestor = superclass(ancestor)
          candidate = qualified(ancestor, name) if ancestor
          return candidate if ancestor && candidate != exclude && @entries.key?(candidate)
        end
        name if name != exclude && @entries.key?(name)
      when Prism::ConstantPathNode
        if node.parent.nil?
          name = node.name.to_s
          name if name != exclude && @entries.key?(name)
        else
          parent = resolve(node.parent, scopes, exclude)
          seen = {}
          while parent && !seen[parent]
            seen[parent] = true
            candidate = qualified(parent, node.name)
            return candidate if candidate != exclude && @entries.key?(candidate)
            parent = superclass(parent)
          end
        end
      end
    end

    def class_alias(name, seen = {})
      return nil unless @writes[name] == 1 && @aliases[name] && !@conditional[name] && !seen[name]
      seen[name] = true
      value, scopes = @aliases[name]
      target = resolve(value, scopes, name)
      return nil unless target
      if @declared_at.fetch(target, 0) > @aliases[name][2]
        raise "class alias target referenced before registration: #{target}"
      end
      if %i[class module].include?(@entries[target])
        return target
      end
      class_alias(target, seen)
    end

    def read(node, name)
      Prism::ConstantReadNode.new(node.send(:source), 0, node.location, 0, name.to_sym)
    end

    def visit(node, scopes)
      return node.map { visit(_1, scopes) } if node.is_a?(Array)
      return node unless node.is_a?(Prism::Node)
      if node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
        name, outer = @headers.fetch(node)
        changes = {name: name.to_sym, constant_path: read(node.constant_path, name), body: visit(node.body, [name, *outer])}
        if node.is_a?(Prism::ClassNode) && node.superclass
          parent = lookup_at(node.superclass, outer, node.superclass.location.start_offset, name)
          if !parent && resolve(node.superclass, outer) == name
            raise "superclass refers to the class being declared: #{name}"
          end
          raise "superclass must be declared before its header" unless parent
          parent = class_alias(parent) || parent
          raise "superclass resolves to a value, not a class" if @entries[parent] != :class
          changes[:superclass] = read(node.superclass, parent)
        end
        return node.copy(**changes)
      end
      if node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)
        name = resolve(node, scopes)
        if name
          if @conditional[name] && @aliases[name]
            value, outer = @aliases[name]
            target = resolve(value, outer, name)
            if target && %i[class module].include?(@entries[target])
              raise "conditional class alias resolution unsupported: #{name}"
            end
          end
          target = class_alias(name)
          if !target && @entries[name] == :value && !name.include?("::") && node.is_a?(Prism::ConstantPathNode) && node.parent.nil?
            return node # preserve explicit ::VALUE rather than re-enter lexical lookup
          end
          if target && node.location.start_offset < @aliases.fetch(name)[2]
            raise "class alias referenced before registration: #{name}"
          end
          return read(node, target || name)
        end
      end
      changes = nil
      Indus.ast_fields(node.class).each do |field|
        value = node.public_send(field)
        mapped = visit(value, scopes)
        (changes ||= {})[field] = mapped unless mapped.equal?(value) || mapped == value
      end
      changes ? node.copy(**changes) : node
    end
  end
end
