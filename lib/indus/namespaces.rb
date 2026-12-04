module Indus
  # Canonical names are registry identities. Lexical scopes remain a separate
  # stack: opening A::B does not implicitly open A for unqualified lookup.
  class Namespaces
    CORE_CLASSES = %w[Object BasicObject Class Module String Array Hash Integer Float Symbol TrueClass FalseClass NilClass Proc Range Struct Data File IO Encoding].freeze
    CORE_MODULES = %w[Kernel Enumerable Comparable Math Process GC Errno].freeze
    INTRINSICS = %i[name to_s inspect class new superclass const_get const_defined? constants].freeze

    def initialize
      @entries = CORE_CLASSES.to_h { [_1, :class] }.merge(CORE_MODULES.to_h { [_1, :module] })
      @headers = {}.compare_by_identity
      @parents = {}
      @super_cache = {}
      @aliases = {}
      @writes = Hash.new(0)
      @conditional = {}
      @declared_at = {}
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

    def collect(nodes, scopes, unconditional = true)
      (nodes || []).each do |node|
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
          @parents[name] ||= [node.superclass, scopes] if node.is_a?(Prism::ClassNode) && node.superclass
          collect(node.body&.body, [name, *scopes], unconditional)
        when Prism::ConstantWriteNode
          name = qualified(scopes.first, node.name)
          if %i[class module].include?(@entries[name])
            raise "constant assignment replaces a class or module: #{name}"
          end
          @entries[name] = :value
          @declared_at[name] ||= node.location.start_offset
          @writes[name] += 1
          @conditional[name] = true unless unconditional
          @aliases[name] = [node.value, scopes, node.location.start_offset]
        when Prism::SingletonClassNode
          owner = node.expression.is_a?(Prism::SelfNode) ? scopes.first : resolve(node.expression, scopes)
          if owner&.include?("::") && (node.body&.body || []).grep(Prism::DefNode).any? { INTRINSICS.include?(_1.name) }
            raise "qualified class intrinsic overrides unsupported: #{owner}"
          end
          collect(node.body&.body, scopes, unconditional)
        when Prism::DefNode
          owner = node.receiver.is_a?(Prism::SelfNode) ? scopes.first : resolve(node.receiver, scopes)
          if owner&.include?("::") && INTRINSICS.include?(node.name)
            raise "qualified class intrinsic overrides unsupported: #{owner}"
          end
        else
          straight = node.is_a?(Prism::StatementsNode)
          collect(node.compact_child_nodes, scopes, unconditional && straight) unless node.is_a?(Prism::DefNode)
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
      changes = {}
      node.class.instance_method(:initialize).parameters.map(&:last).each do |field|
        next if %i[source node_id location flags].include?(field) || !node.respond_to?(field)
        value = node.public_send(field)
        mapped = visit(value, scopes)
        changes[field] = mapped unless mapped.equal?(value) || mapped == value
      end
      changes.empty? ? node : node.copy(**changes)
    end
  end
end
