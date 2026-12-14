# frozen_string_literal: true

module Indus
  # Closed-world refusal-first loader for literal Module#autoload / Kernel#autoload
  # declarations (`autoload :Const, "path"`).
  #
  # Restricted sound scope (v2):
  # - Fast-path O(1) no-op when `autoload` does not appear in source.
  # - Accepts ONLY unconditional top-level or top-level-anchored `module`/`class`
  #   literal 2-arg `autoload :Const, "path"` declarations with provably no
  #   user/global/inherited/metaprogrammed `autoload` override.
  # - Accepts ONLY provably executed straight-line top-level first-evaluated
  #   direct reads (zero eager hoisting; no `pure_declarations?` heuristic).
  # - Any delayed/def/block/branch/rescue read, earlier sub-expression effect,
  #   cycle, top-level local collision, or dynamic `defined?`/`const_defined?`/
  #   `autoload?` query explicitly refuses with RequireError.
  # - Never fabricates `nil` for unknown receivers or custom `#autoload?`.
  # - Shares the canonical File.realpath `seen` table with `require`.
  module Loader
    GLOBAL_AUTOLOAD_OWNERS = %w[Kernel Module Class Object BasicObject].freeze
    CORE_SUPERCLASSES = %w[
      Object BasicObject StandardError Exception RuntimeError ArgumentError
      TypeError NameError NoMethodError IndexError KeyError RangeError IOError
      SystemCallError ScriptError LoadError SyntaxError NotImplementedError
      String Array Hash Struct Data
    ].freeze
    CONSTANT_NAME = /\A[A-Z]\w*\z/

    module_function

    def expand_autoloads(src, dir, seen = {}, native: nil)
      return src unless src.include?("autoload")

      pending = {}
      loaded = {}
      all_registered = {}
      overridden_namespaces = {}
      superclasses = {}

      loop do
        parsed = Prism.parse(src)
        raise RequireError, "syntax error: #{parsed.errors.first.message}" unless parsed.success?

        ast = parsed.value
        defined_consts = {}
        superclasses = {}
        collect_defined_constants(ast.statements.body, [], defined_consts, superclasses)

        global_override = collect_overridden_namespaces(
          ast.statements.body, [], overridden_namespaces, defined_consts, superclasses
        )
        return src if global_override && all_registered.empty?

        autoload_replacements = []
        unless global_override
          collect_autoload_declarations(
            ast.statements.body, [], {}, overridden_namespaces, superclasses,
            pending, loaded, all_registered, autoload_replacements
          )
        end

        unless autoload_replacements.empty?
          src = apply_byte_replacements(src, autoload_replacements)
          adjust_offsets_for_replacements(pending, loaded, autoload_replacements)
          parsed = Prism.parse(src)
          raise RequireError, "syntax error: #{parsed.errors.first.message}" unless parsed.success?
          ast = parsed.value
          defined_consts = {}
          superclasses = {}
          collect_defined_constants(ast.statements.body, [], defined_consts, superclasses)
        end

        break if pending.empty?

        references = find_autoload_references(ast, pending, defined_consts, superclasses)
        break if references.empty?

        splices = Hash.new { |hash, key| hash[key] = [] }
        newly_loaded = false

        # Process triggered constants in earliest-reference order (CRuby left-to-right).
        ordered = references.sort_by { |_, info| info[:first_offset] }
        ordered.each do |const_fqn, info|
          entry = pending.delete(const_fqn)
          next unless entry

          # Enforce straight-line first-evaluated direct-read gate BEFORE touching disk
          # so delayed/uncalled/branched/missing references refuse without eager loading.
          target_stmt = require_straight_line_trigger!(const_fqn, entry, info)

          expanded_body = expand_autoload_feature(const_fqn, entry[:feature], dir, seen, native: native)
          loaded[const_fqn] = {
            feature: entry[:feature],
            registered_offset: entry[:offset],
            target_stmt_offset: target_stmt.location.start_offset,
          }
          newly_loaded = true
          next if expanded_body.empty?

          expanded_parsed = Prism.parse(expanded_body)
          unless expanded_parsed.success?
            raise RequireError, "syntax error in autoload #{const_fqn}: #{expanded_parsed.errors.first.message}"
          end

          if (ast.locals & expanded_parsed.value.locals).any?
            raise RequireError,
              "autoload #{const_fqn} (#{entry[:feature].inspect}): top-level local variable collision is not supported yet"
          end

          check_autoload_cycle!(const_fqn, expanded_parsed.value, target_stmt, defined_consts, superclasses, loaded)
          splices[target_stmt.location.start_offset] << [info[:first_offset], expanded_body]
        end

        break unless newly_loaded

        unless splices.empty?
          insertions = splices.map do |offset, chunks|
            combined = chunks.sort_by(&:first).map(&:last).join("\n")
            [offset, "\n#{combined}\n"]
          end
          src = insert_at_offsets(src, insertions)
          adjust_offsets_for_insertions(pending, loaded, insertions)
          src = Indus.expand_closed_requires(src, seen, native) if native
        end
      end

      rewrite_autoload_queries(src, pending, loaded, all_registered, overridden_namespaces)
    end

    def static_constant_path?(node)
      case node
      when Prism::ConstantReadNode then true
      when Prism::ConstantPathNode then node.parent.nil? || static_constant_path?(node.parent)
      else false
      end
    end

    def collect_overridden_namespaces(nodes, scopes, overridden, defined_consts, superclasses)
      global_override = false
      (nodes || []).each do |node|
        case node
        when Prism::DefNode
          overridden[nil] = true if scopes.empty? && node.name == :autoload
        when Prism::AliasMethodNode
          overridden[nil] = true if scopes.empty? && symbol_or_string_value(node.new_name) == "autoload"
        when Prism::CallNode
          overridden[nil] = true if scopes.empty? && autoload_metaprogramming_call?(node)
        when Prism::ModuleNode, Prism::ClassNode
          next unless static_constant_path?(node.constant_path)

          fqn = qualify_declaration(node.constant_path, scopes, defined_consts, superclasses)
          body = node.body&.body || []
          if GLOBAL_AUTOLOAD_OWNERS.include?(fqn) && body.any? { global_owner_overrides_autoload?(_1) }
            global_override = true
          elsif body.any? { namespace_overrides_autoload?(_1) }
            overridden[fqn] = true
          elsif node.is_a?(Prism::ClassNode) && node.superclass
            sup = superclasses[fqn]
            if sup.nil? || (!defined_consts.key?(sup) && !CORE_SUPERCLASSES.include?(sup))
              overridden[fqn] = true
            end
          end
          child_global = collect_overridden_namespaces(body, [fqn, *scopes], overridden, defined_consts, superclasses)
          global_override ||= child_global
        end
      end
      global_override
    end

    def global_owner_overrides_autoload?(statement)
      case statement
      when Prism::DefNode
        statement.name == :autoload
      when Prism::AliasMethodNode
        symbol_or_string_value(statement.new_name) == "autoload"
      when Prism::CallNode
        (statement.receiver.nil? && %i[include prepend extend].include?(statement.name)) ||
          autoload_metaprogramming_call?(statement)
      when Prism::SingletonClassNode
        statement.expression.is_a?(Prism::SelfNode) &&
          (statement.body&.body || []).any? { global_owner_overrides_autoload?(_1) }
      else
        false
      end
    end

    def namespace_overrides_autoload?(statement)
      case statement
      when Prism::CallNode
        (statement.receiver.nil? && statement.name == :extend) ||
          autoload_metaprogramming_call?(statement)
      when Prism::DefNode
        statement.name == :autoload && statement.receiver.is_a?(Prism::SelfNode)
      when Prism::AliasMethodNode
        symbol_or_string_value(statement.new_name) == "autoload"
      when Prism::SingletonClassNode
        statement.expression.is_a?(Prism::SelfNode) &&
          (statement.body&.body || []).any? { global_owner_overrides_autoload?(_1) }
      else
        false
      end
    end

    def autoload_metaprogramming_call?(node)
      return false unless node.is_a?(Prism::CallNode) && node.receiver.nil?

      args = node.arguments&.arguments || []
      case node.name
      when :define_method, :define_singleton_method, :alias_method
        symbol_or_string_value(args.first) == "autoload"
      else
        false
      end
    end

    def symbol_or_string_value(node)
      return node.unescaped if node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)

      nil
    end

    def namespace_overridden?(owner, overridden, superclasses)
      return true if overridden[owner]
      return false if owner.nil?

      visited = {}
      current = superclasses[owner]
      while current && !visited[current]
        return true if overridden[current]

        visited[current] = true
        current = superclasses[current]
      end
      false
    end

    def collect_autoload_declarations(nodes, scopes, defined_consts, overridden, superclasses, pending, loaded, all_registered, replacements)
      (nodes || []).each do |node|
        case node
        when Prism::ModuleNode, Prism::ClassNode
          next unless static_constant_path?(node.constant_path)

          fqn = qualify_declaration(node.constant_path, scopes, defined_consts, superclasses)
          defined_consts[fqn] ||= node.location.start_offset unless pending.key?(fqn)
          collect_autoload_declarations(
            node.body&.body, [fqn, *scopes], defined_consts, overridden, superclasses,
            pending, loaded, all_registered, replacements
          )
        when Prism::ConstantWriteNode
          fqn = qualify_name(scopes.first, node.name)
          defined_consts[fqn] ||= node.location.start_offset
          pending.delete(fqn)
        when Prism::ConstantPathWriteNode
          if static_constant_path?(node.target)
            fqn = qualify_declaration(node.target, scopes, defined_consts, superclasses)
            defined_consts[fqn] ||= node.location.start_offset
            pending.delete(fqn)
          end
        when Prism::CallNode
          next unless literal_autoload_call?(node)

          owner = scopes.first
          next if namespace_overridden?(owner, overridden, superclasses)

          const_name = node.arguments.arguments[0].unescaped
          feature = node.arguments.arguments[1].unescaped
          fqn = qualify_name(owner, const_name)

          unless defined_consts.key?(fqn) || loaded.key?(fqn)
            entry = {
              owner: owner,
              const: const_name,
              feature: feature,
              offset: node.location.start_offset,
            }
            pending[fqn] = entry
            all_registered[fqn] = entry
          end
          replacements << [node.location, "nil"]
        end
      end
    end

    def literal_autoload_call?(node)
      return false unless node.is_a?(Prism::CallNode) && node.receiver.nil? && node.name == :autoload && !node.block

      args = node.arguments&.arguments
      return false unless args&.size == 2

      first, second = args
      (first.is_a?(Prism::SymbolNode) || first.is_a?(Prism::StringNode)) &&
        CONSTANT_NAME.match?(first.unescaped) &&
        second.is_a?(Prism::StringNode)
    end

    def find_autoload_references(ast, pending, defined_consts, superclasses)
      references = {}
      record = ->(fqn, offset, top_stmt, dynamic, in_def) do
        entry = pending[fqn]
        return unless entry
        return if !in_def && offset < entry[:offset]

        info = references[fqn] ||= {
          first_offset: offset,
          first_top_stmt: top_stmt,
          first_unconditional_stmt: nil,
          first_unconditional_offset: nil,
          has_dynamic_before_unconditional: false,
        }
        if offset < info[:first_offset]
          info[:first_offset] = offset
          info[:first_top_stmt] = top_stmt
        end
        if dynamic
          if info[:first_unconditional_stmt].nil? ||
              top_stmt.location.start_offset < info[:first_unconditional_stmt].location.start_offset
            info[:has_dynamic_before_unconditional] = true
          end
        elsif info[:first_unconditional_stmt].nil? ||
            top_stmt.location.start_offset < info[:first_unconditional_stmt].location.start_offset
          info[:first_unconditional_stmt] = top_stmt
          info[:first_unconditional_offset] = offset
        end
      end

      ast.statements.body.each do |top_stmt|
        walk_references(top_stmt, [], top_stmt, false, false, pending, defined_consts, superclasses, record)
      end

      references
    end

    def walk_references(node, scopes, top_stmt, dynamic, in_def, pending, defined_consts, superclasses, record)
      return unless node.is_a?(Prism::Node)

      case node
      when Prism::DefinedNode
        return
      when Prism::ModuleNode, Prism::ClassNode
        if static_constant_path?(node.constant_path)
          fqn = qualify_declaration(node.constant_path, scopes, defined_consts, superclasses, pending)
          record.call(fqn, node.location.start_offset, top_stmt, dynamic, in_def)
          walk_constant_path_parents(node.constant_path, scopes, top_stmt, dynamic, in_def, pending, defined_consts, superclasses, record)
          if node.is_a?(Prism::ClassNode) && node.superclass
            walk_references(node.superclass, scopes, top_stmt, dynamic, in_def, pending, defined_consts, superclasses, record)
          end
          walk_references(node.body, [fqn, *scopes], top_stmt, dynamic, in_def, pending, defined_consts, superclasses, record)
          return
        end
      when Prism::ConstantReadNode
        fqn = resolve_constant_read(node.name.to_s, scopes, pending, defined_consts, superclasses)
        record.call(fqn, node.location.start_offset, top_stmt, dynamic, in_def) if fqn
        return
      when Prism::ConstantPathNode
        if static_constant_path?(node)
          walk_constant_path_parents(node, scopes, top_stmt, dynamic, in_def, pending, defined_consts, superclasses, record)
          fqn = resolve_constant_path(node, scopes, pending, defined_consts, superclasses)
          record.call(fqn, node.location.start_offset, top_stmt, dynamic, in_def) if fqn
          return
        end
      when Prism::ConstantWriteNode
        walk_references(node.value, scopes, top_stmt, dynamic, in_def, pending, defined_consts, superclasses, record)
        return
      when Prism::ConstantPathWriteNode
        if static_constant_path?(node.target)
          walk_constant_path_parents(node.target, scopes, top_stmt, dynamic, in_def, pending, defined_consts, superclasses, record)
        end
        walk_references(node.value, scopes, top_stmt, dynamic, in_def, pending, defined_consts, superclasses, record)
        return
      when Prism::CallNode
        if node.name == :const_get && !node.block && node.arguments&.arguments&.size == 1
          arg = node.arguments.arguments.first
          if arg.is_a?(Prism::SymbolNode) || arg.is_a?(Prism::StringNode)
            owner = if node.receiver.nil?
              scopes.first
            elsif static_constant_path?(node.receiver)
              resolve_constant_node(node.receiver, scopes, pending, defined_consts, superclasses)
            end
            if owner || node.receiver.nil?
              fqn = lookup_in_owner_and_ancestors(owner, arg.unescaped, pending, defined_consts, superclasses)
              record.call(fqn, node.location.start_offset, top_stmt, dynamic, in_def) if fqn
            end
          end
        end
      end

      child_dynamic = dynamic || dynamic_control_node?(node)
      child_in_def = in_def || node.is_a?(Prism::DefNode)
      node.compact_child_nodes.each do |child|
        walk_references(child, scopes, top_stmt, child_dynamic, child_in_def, pending, defined_consts, superclasses, record)
      end
    end

    def walk_constant_path_parents(node, scopes, top_stmt, dynamic, in_def, pending, defined_consts, superclasses, record)
      return unless node.is_a?(Prism::ConstantPathNode) && node.parent

      walk_constant_path_parents(node.parent, scopes, top_stmt, dynamic, in_def, pending, defined_consts, superclasses, record)
      fqn = resolve_constant_node(node.parent, scopes, pending, defined_consts, superclasses)
      record.call(fqn, node.parent.location.start_offset, top_stmt, dynamic, in_def) if fqn
    end

    def dynamic_control_node?(node)
      node.is_a?(Prism::DefNode) ||
        node.is_a?(Prism::BlockNode) ||
        node.is_a?(Prism::LambdaNode) ||
        node.is_a?(Prism::IfNode) ||
        node.is_a?(Prism::UnlessNode) ||
        node.is_a?(Prism::CaseNode) ||
        node.is_a?(Prism::CaseMatchNode) ||
        node.is_a?(Prism::WhileNode) ||
        node.is_a?(Prism::UntilNode) ||
        node.is_a?(Prism::ForNode) ||
        node.is_a?(Prism::RescueNode) ||
        node.is_a?(Prism::RescueModifierNode) ||
        (node.is_a?(Prism::BeginNode) && (!node.rescue_clause.nil? || !node.ensure_clause.nil?)) ||
        node.is_a?(Prism::AndNode) ||
        node.is_a?(Prism::OrNode)
    end

    def require_straight_line_trigger!(const_fqn, entry, info)
      unconditional = info[:first_unconditional_stmt]
      if unconditional.nil? || info[:has_dynamic_before_unconditional]
        raise RequireError,
          "autoload #{const_fqn} (#{entry[:feature].inspect}): delayed or conditional autoload trigger requires runtime thunk (not supported yet)"
      end

      if preceded_by_side_effect?(unconditional, info[:first_unconditional_offset])
        raise RequireError,
          "autoload #{const_fqn} (#{entry[:feature].inspect}): earlier expression effects before constant read require runtime trigger order (not supported yet)"
      end

      unconditional
    end

    # Strictly conservative: returns true unless every sub-expression evaluated
    # before `target_offset` inside `node` is provably effect-free.
    def preceded_by_side_effect?(node, target_offset)
      return false unless node.is_a?(Prism::Node)
      return false if node.location.start_offset >= target_offset
      return !pure_literal_expr?(node) if node.location.end_offset <= target_offset

      case node
      when Prism::ConstantReadNode, Prism::ConstantPathNode
        false
      when Prism::ModuleNode, Prism::ClassNode
        if node.is_a?(Prism::ClassNode) && node.superclass && node.superclass.location.start_offset < target_offset
          return preceded_by_side_effect?(node.superclass, target_offset)
        end
        return true if node.body && target_offset >= node.body.location.start_offset

        false
      when Prism::StatementsNode
        node.body.any? { preceded_by_side_effect?(_1, target_offset) }
      when Prism::ParenthesesNode
        node.body ? preceded_by_side_effect?(node.body, target_offset) : false
      when Prism::LocalVariableWriteNode, Prism::InstanceVariableWriteNode,
           Prism::ClassVariableWriteNode, Prism::GlobalVariableWriteNode,
           Prism::ConstantWriteNode, Prism::ConstantPathWriteNode
        preceded_by_side_effect?(node.value, target_offset)
      when Prism::CallNode
        return true if node.receiver && preceded_by_side_effect?(node.receiver, target_offset)

        (node.arguments&.arguments || []).any? { preceded_by_side_effect?(_1, target_offset) }
      when Prism::ArrayNode
        node.elements.any? { preceded_by_side_effect?(_1, target_offset) }
      when Prism::HashNode
        node.elements.any? do |element|
          if element.is_a?(Prism::AssocNode)
            preceded_by_side_effect?(element.key, target_offset) || preceded_by_side_effect?(element.value, target_offset)
          else
            true
          end
        end
      else
        true
      end
    end

    def pure_literal_expr?(node)
      case node
      when Prism::IntegerNode, Prism::FloatNode, Prism::RationalNode, Prism::ImaginaryNode,
           Prism::StringNode, Prism::SymbolNode, Prism::TrueNode, Prism::FalseNode,
           Prism::NilNode, Prism::RegularExpressionNode
        true
      when Prism::ArrayNode
        node.elements.all? { pure_literal_expr?(_1) }
      when Prism::HashNode
        node.elements.all? { _1.is_a?(Prism::AssocNode) && pure_literal_expr?(_1.key) && pure_literal_expr?(_1.value) }
      when Prism::RangeNode
        (node.left.nil? || pure_literal_expr?(node.left)) && (node.right.nil? || pure_literal_expr?(node.right))
      when Prism::ParenthesesNode
        body = node.body&.body || []
        body.size == 1 && pure_literal_expr?(body.first)
      else
        false
      end
    end

    def resolve_constant_node(node, scopes, pending, defined_consts, superclasses = {})
      case node
      when Prism::ConstantReadNode
        resolve_constant_read(node.name.to_s, scopes, pending, defined_consts, superclasses)
      when Prism::ConstantPathNode
        resolve_constant_path(node, scopes, pending, defined_consts, superclasses)
      end
    end

    def resolve_constant_read(name, scopes, pending, defined_consts, superclasses = {})
      scopes.each do |scope|
        candidate = qualify_name(scope, name)
        return candidate if pending.key?(candidate) || defined_consts.key?(candidate)
      end
      if (current_scope = scopes.first)
        found = lookup_in_ancestors(current_scope, name, pending, defined_consts, superclasses)
        return found if found
      end
      return name if pending.key?(name) || defined_consts.key?(name)

      nil
    end

    def lookup_in_owner_and_ancestors(owner, name, pending, defined_consts, superclasses)
      direct = qualify_name(owner, name)
      return direct if pending.key?(direct) || defined_consts.key?(direct)
      return lookup_in_ancestors(owner, name, pending, defined_consts, superclasses) if owner

      nil
    end

    def lookup_in_ancestors(owner, name, pending, defined_consts, superclasses)
      visited = {}
      current = superclasses[owner]
      while current && !visited[current]
        candidate = qualify_name(current, name)
        return candidate if pending.key?(candidate) || defined_consts.key?(candidate)

        visited[current] = true
        current = superclasses[current]
      end
      nil
    end

    def resolve_constant_path(node, scopes, pending, defined_consts, superclasses = {})
      if node.parent.nil?
        node.name.to_s
      else
        parent_fqn = resolve_constant_node(node.parent, scopes, pending, defined_consts, superclasses)
        return nil unless parent_fqn

        lookup_in_owner_and_ancestors(parent_fqn, node.name.to_s, pending, defined_consts, superclasses) ||
          qualify_name(parent_fqn, node.name)
      end
    end

    def expand_autoload_feature(const_fqn, feature, dir, seen, native: nil)
      if (native_feature = native&.find_feature(feature))
        return "" if Indus.empty_native_feature?(native_feature)
        return "" if seen[native_feature.path]

        seen[native_feature.path] = true
        return Indus.expand_required_file(native_feature.path, seen, native: native, source: native_feature.source)
      end

      if !feature.start_with?(".", "/")
        return "" if Indus::BUILTIN_LIBS.include?(feature)

        filename = feature.end_with?(".rb") ? feature : "#{feature}.rb"
        path = Indus.load_path.map { |entry| File.join(entry, filename) }.find { File.file?(_1) }
        unless path
          raise RequireError,
            "autoload #{const_fqn} '#{feature}': no Ruby source found (searched #{Indus.load_path.size} load-path entries)"
        end
      else
        filename = feature.end_with?(".rb") ? feature : "#{feature}.rb"
        path = File.expand_path(filename, dir)
        raise RequireError, "autoload #{const_fqn} '#{feature}': no such file #{path}" unless File.file?(path)
      end

      path = File.expand_path(path)
      identity = File.realpath(path)
      return "" if seen[identity]

      seen[identity] = true
      Indus.expand_required_file(path, seen, native: native)
    rescue RequireError => error
      raise RequireError, "autoload #{const_fqn} -> #{error.message}" unless error.message.start_with?("autoload ")

      raise
    end

    def check_autoload_cycle!(const_fqn, expanded_ast, target_stmt, defined_consts, superclasses, loaded)
      target_offset = target_stmt.location.start_offset
      in_progress = {}
      loaded.each_key do |name|
        def_offset = defined_consts[name]
        in_progress[name] = true if def_offset && def_offset > target_offset
      end
      in_progress[const_fqn] = true
      return if in_progress.empty?

      expanded_defined = {}
      collect_defined_constants(expanded_ast.statements.body, [], expanded_defined, {})
      walk_cycle = ->(node, scopes, in_def) do
        return unless node.is_a?(Prism::Node)
        return if node.is_a?(Prism::DefinedNode) || in_def

        case node
        when Prism::DefNode
          return
        when Prism::ModuleNode, Prism::ClassNode
          if static_constant_path?(node.constant_path)
            fqn = qualify_declaration(node.constant_path, scopes, defined_consts, superclasses)
            walk_cycle.call(node.superclass, scopes, false) if node.is_a?(Prism::ClassNode) && node.superclass
            walk_cycle.call(node.body, [fqn, *scopes], false)
            return
          end
        when Prism::ConstantReadNode
          fqn = resolve_constant_read(node.name.to_s, scopes, in_progress, defined_consts, superclasses)
          if fqn && in_progress[fqn]
            def_in_self = expanded_defined[fqn]
            if def_in_self.nil? || node.location.start_offset < def_in_self
              raise RequireError, "autoload cycle involving #{fqn} is not supported yet"
            end
          end
          return
        when Prism::ConstantPathNode
          if static_constant_path?(node)
            fqn = resolve_constant_path(node, scopes, in_progress, defined_consts, superclasses)
            if fqn && in_progress[fqn]
              def_in_self = expanded_defined[fqn]
              if def_in_self.nil? || node.location.start_offset < def_in_self
                raise RequireError, "autoload cycle involving #{fqn} is not supported yet"
              end
            end
            return
          end
        end

        node.compact_child_nodes.each { walk_cycle.call(_1, scopes, false) }
      end
      walk_cycle.call(expanded_ast, [], false)
    end

    def rewrite_autoload_queries(src, pending, loaded, all_registered, overridden_namespaces)
      return src if all_registered.empty?

      parsed = Prism.parse(src)
      return src unless parsed.success?

      ast = parsed.value
      defined_consts = {}
      query_supers = {}
      collect_defined_constants(ast.statements.body, [], defined_consts, query_supers)

      replacements = []
      ast.statements.body.each do |top_stmt|
        walk_autoload_queries(
          top_stmt, [], false, pending, loaded, defined_consts,
          overridden_namespaces, query_supers, replacements
        )
      end

      return src if replacements.empty?

      apply_byte_replacements(src, replacements)
    end

    def collect_defined_constants(nodes, scopes, defined_consts, superclasses = {})
      (nodes || []).each do |node|
        case node
        when Prism::ModuleNode, Prism::ClassNode
          next unless static_constant_path?(node.constant_path)

          fqn = qualify_declaration(node.constant_path, scopes, defined_consts, superclasses)
          defined_consts[fqn] ||= node.location.start_offset
          if node.is_a?(Prism::ClassNode) && node.superclass && static_constant_path?(node.superclass)
            sup = resolve_constant_node(node.superclass, scopes, {}, defined_consts, superclasses) ||
              qualify_declaration(node.superclass, scopes, defined_consts, superclasses)
            superclasses[fqn] ||= sup if sup
          end
          collect_defined_constants(node.body&.body, [fqn, *scopes], defined_consts, superclasses)
        when Prism::ConstantWriteNode
          fqn = qualify_name(scopes.first, node.name)
          defined_consts[fqn] ||= node.location.start_offset
        when Prism::ConstantPathWriteNode
          if static_constant_path?(node.target)
            fqn = qualify_declaration(node.target, scopes, defined_consts, superclasses)
            defined_consts[fqn] ||= node.location.start_offset
          end
        end
      end
    end

    def walk_autoload_queries(node, scopes, dynamic, pending, loaded, defined_consts, overridden, superclasses, out)
      return unless node.is_a?(Prism::Node)

      case node
      when Prism::ModuleNode, Prism::ClassNode
        if static_constant_path?(node.constant_path)
          fqn = qualify_declaration(node.constant_path, scopes, defined_consts, superclasses)
          if node.is_a?(Prism::ClassNode) && node.superclass
            walk_autoload_queries(node.superclass, scopes, dynamic, pending, loaded, defined_consts, overridden, superclasses, out)
          end
          walk_autoload_queries(node.body, [fqn, *scopes], dynamic, pending, loaded, defined_consts, overridden, superclasses, out)
          return
        end
      when Prism::DefinedNode
        if static_constant_path?(node.value)
          fqn = resolve_constant_node(node.value, scopes, pending, defined_consts, superclasses)
          if fqn && (entry = pending[fqn])
            if dynamic
              raise RequireError, "defined?(#{fqn}) on unloaded autoload inside dynamic control flow is not supported yet"
            end
            if node.location.start_offset > entry[:offset]
              out << [node.location, '"constant"']
              return
            end
          end
        end
      when Prism::CallNode
        if !node.block && node.arguments&.arguments&.size == 1 && %i[const_defined? autoload?].include?(node.name)
          arg = node.arguments.arguments.first
          if arg.is_a?(Prism::SymbolNode) || arg.is_a?(Prism::StringNode)
            owner = if node.receiver.nil?
              scopes.first
            elsif static_constant_path?(node.receiver)
              resolve_constant_node(node.receiver, scopes, pending, defined_consts, superclasses)
            end
            if (owner || node.receiver.nil?) && !namespace_overridden?(owner, overridden, superclasses)
              fqn = lookup_in_owner_and_ancestors(owner, arg.unescaped, pending, loaded, superclasses) ||
                qualify_name(owner, arg.unescaped)
              if node.name == :const_defined? && (entry = pending[fqn])
                if dynamic
                  raise RequireError, "const_defined?(#{arg.unescaped.inspect}) on unloaded autoload #{fqn} inside dynamic control flow is not supported yet"
                end
                if node.location.start_offset > entry[:offset]
                  out << [node.location, "true"]
                  return
                end
              elsif node.name == :autoload?
                if (entry = pending[fqn])
                  if dynamic
                    raise RequireError, "autoload?(#{arg.unescaped.inspect}) inside dynamic control flow is not supported yet"
                  end
                  value = node.location.start_offset > entry[:offset] ? entry[:feature].dump : "nil"
                  out << [node.location, value]
                  return
                elsif (entry = loaded[fqn])
                  load_offset = entry[:target_stmt_offset]
                  if dynamic || load_offset.nil?
                    raise RequireError, "autoload?(#{arg.unescaped.inspect}) inside dynamic control flow is not supported yet"
                  end
                  value = if node.location.start_offset > entry[:registered_offset] && node.location.start_offset < load_offset
                    entry[:feature].dump
                  else
                    "nil"
                  end
                  out << [node.location, value]
                  return
                end
              end
            end
          end
        end
      end

      child_dynamic = dynamic || dynamic_control_node?(node)
      node.compact_child_nodes.each do |child|
        walk_autoload_queries(child, scopes, child_dynamic, pending, loaded, defined_consts, overridden, superclasses, out)
      end
    end

    def qualify_declaration(path_node, scopes, defined_consts = {}, superclasses = {}, pending = {})
      case path_node
      when Prism::ConstantReadNode
        qualify_name(scopes.first, path_node.name)
      when Prism::ConstantPathNode
        if path_node.parent.nil?
          path_node.name.to_s
        else
          parent = resolve_constant_node(path_node.parent, scopes, pending, defined_consts, superclasses) ||
            qualify_declaration(path_node.parent, scopes, defined_consts, superclasses, pending)
          qualify_name(parent, path_node.name)
        end
      end
    end

    def qualify_name(scope, name)
      scope && !scope.empty? && scope != "Object" ? "#{scope}::#{name}" : name.to_s
    end

    def apply_byte_replacements(src, replacements)
      return src if replacements.empty?

      result = src.b
      replacements.sort_by { |location, _| location.start_offset }.reverse_each do |location, replacement|
        result = result.byteslice(0, location.start_offset) + replacement.b + result.byteslice(location.end_offset..)
      end
      result.force_encoding(src.encoding)
    end

    def insert_at_offsets(src, insertions)
      return src if insertions.empty?

      result = src.b
      insertions.sort_by(&:first).reverse_each do |offset, text|
        result = result.byteslice(0, offset) + text.b + result.byteslice(offset..)
      end
      result.force_encoding(src.encoding)
    end

    def adjust_offsets_for_replacements(pending, loaded, replacements)
      sorted = replacements.sort_by { |location, _| location.start_offset }.reverse
      shift = ->(pos) do
        return nil unless pos

        sorted.each do |location, replacement|
          delta = replacement.b.bytesize - (location.end_offset - location.start_offset)
          if pos >= location.end_offset
            pos += delta
          elsif pos > location.start_offset
            pos = location.start_offset
          end
        end
        pos
      end
      pending.each_value { |entry| entry[:offset] = shift.call(entry[:offset]) }
      loaded.each_value do |entry|
        entry[:registered_offset] = shift.call(entry[:registered_offset])
        entry[:target_stmt_offset] = shift.call(entry[:target_stmt_offset])
      end
    end

    def adjust_offsets_for_insertions(pending, loaded, insertions)
      sorted = insertions.sort_by(&:first).reverse
      shift = ->(pos) do
        return nil unless pos

        sorted.each do |offset, text|
          pos += text.b.bytesize if pos >= offset
        end
        pos
      end
      pending.each_value { |entry| entry[:offset] = shift.call(entry[:offset]) }
      loaded.each_value do |entry|
        entry[:registered_offset] = shift.call(entry[:registered_offset])
        entry[:target_stmt_offset] = shift.call(entry[:target_stmt_offset])
      end
    end
  end
end
