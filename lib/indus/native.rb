# Explicit native bindings for the opt-in in-process compiler boundary.
# No extension loading, general Ruby callback trampolines, or process-global symbol lookup.
require "fiddle"

module Indus
  module Native
    class Error < StandardError; end

    class Signature
      ARGUMENTS = %i[int32 size_t pointer].freeze
      RESULTS = [*ARGUMENTS, :void].freeze

      attr_reader :name, :arguments, :result, :address, :library

      def initialize(library, name, arguments:, result:)
        unless name.is_a?(String) && !name.empty? && !name.include?("\0")
          raise Error, "native symbol must be a nonempty String without NUL"
        end
        unless arguments.is_a?(Array) && arguments.size <= 9 && arguments.all? { ARGUMENTS.include?(_1) }
          raise Error, "native signature supports at most nine fixed int32/size_t/pointer arguments; no callbacks or variadics"
        end
        raise Error, "unsupported native result #{result.inspect}" unless RESULTS.include?(result)

        @library = library
        @name = name.dup.freeze
        @arguments = arguments.dup.freeze
        @result = result
        @address = library.symbol(@name)
        freeze
      end
    end

    class Library
      attr_reader :path

      def initialize(path)
        unless path.is_a?(String) && !path.empty? && !path.include?("\0")
          raise Error, "native library needs an explicit nonempty path without NUL"
        end
        @path = path.dup.freeze
        @handle = Fiddle.dlopen(@path)
      rescue Fiddle::DLError => error
        raise Error, "native library load failed: #{error.message}"
      end

      def symbol(name)
        @handle[name]
      rescue Fiddle::DLError => error
        raise Error, "native symbol #{name.inspect} unavailable: #{error.message}"
      end
    end

    Root = Struct.new(:key, :allocator, :release_key, :slot, keyword_init: true)
    PermanentRoot = Struct.new(:key, :type, :slot, :active_slot, keyword_init: true)
    MANAGED_FACTORIES = {
      rational_new2: [:__rational_new2, [:int, :int].freeze].freeze,
      permanent_usascii_string: [:__source_usascii_string, [:str].freeze].freeze,
      permanent_freeze_string: [:__source_permanent_freeze_string, [:str].freeze].freeze,
      permanent_freeze_string_array: [:__source_permanent_freeze_array, [[:arr, :str].freeze].freeze].freeze,
    }.freeze
    DeferredMethod = Struct.new(:key, :owner, :name, :kind, :arity, :visibility, :source_function, :callback_key, :slot, :active_slot, keyword_init: true)
    SingletonUndef = Struct.new(:key, :owner, :name, :active_slot, keyword_init: true)
    UnavailableAllocator = Struct.new(:key, :owner, :source_function, :callback_key, :slot, :active_slot, keyword_init: true)
    ManagedConst = Struct.new(:owner, :name, :slot, :root, keyword_init: true)
    Feature = Struct.new(:path, :source, keyword_init: true)

    class Registry
      def initialize
        @class_contracts = {}
        @arena_classes = {}
        @inline_classes = {}
        @reference_methods = {}
        @reference_own_methods = {}
        @features = {}
        @callbacks = {}
        @word_layouts = {}
        @roots = {}
        @bindings = {}
        @managed_bindings = {}
        @permanent_roots = {}
        @managed_consts = {}
        @unavailable_allocators = {}
        @deferred_methods = {}
        @deferred_method_targets = {}
        @singleton_undefs = {}
        @singleton_undef_targets = {}
        @sealed = false
      end

      # Source-imported C API operations execute as ordinary managed IR calls.
      # Deliberately NOT a callback address or a native VALUE ABI.
      def managed_bind(key, operation:)
        raise Error, "native registry is sealed" if @sealed
        raise Error, "managed binding needs a unique Symbol" unless key.is_a?(Symbol) && !@managed_bindings.key?(key)
        unless MANAGED_FACTORIES.key?(operation)
          raise Error, "unsupported managed source operation"
        end
        @managed_bindings[key] = operation
      end

      def fetch_managed(key) = @managed_bindings.fetch(key) { raise Error, "unregistered managed source operation #{key}" }
      def source_values? = @managed_bindings.values.any? { _1 != :rational_new2 }

      def permanent_root(key, type:)
        raise Error, "native registry is sealed" if @sealed
        unless key.is_a?(Symbol) && /\A[a-zA-Z_]\w*\z/.match?(key.to_s) && !@permanent_roots.key?(key) && (%i[Rational int float str].include?(type) || type == [:arr, :str])
          raise Error, "permanent root needs a unique identifier and supported value type"
        end
        @permanent_roots[key] = PermanentRoot.new(key: key, type: type.is_a?(Array) ? type.dup.freeze : type, slot: :"__native_permanent_#{key}", active_slot: :"__native_permanent_active_#{key}").freeze
      end
      def deferred_method(key, owner:, name:, kind:, arity:, visibility: :public, source_function:, callback_key:)
        raise Error, "native registry is sealed" if @sealed
        unless key.is_a?(Symbol) && /\A[a-zA-Z_]\w*\z/.match?(key.to_s) && !@deferred_methods.key?(key) &&
            owner.is_a?(Symbol) && /\A[A-Z]\w*(?:::[A-Z]\w*)*\z/.match?(owner.to_s) && name.is_a?(Symbol) &&
            %i[singleton instance].include?(kind) && arity.is_a?(Integer) && arity >= -1 &&
            %i[public private].include?(visibility) && source_function.is_a?(Symbol) && /\A[a-zA-Z_]\w*\z/.match?(source_function.to_s)
          raise Error, "deferred method requires exact unique key/owner/name/kind/arity/visibility/source function"
        end
        target = [owner, kind, name].freeze
        raise Error, "duplicate deferred method target" if @deferred_method_targets.key?(target)
        raise Error, "method callback getter must return a native pointer" unless fetch(callback_key).result == :pointer
        entry = DeferredMethod.new(key: key, owner: owner, name: name, kind: kind, arity: arity, visibility: visibility,
          source_function: source_function, callback_key: callback_key, slot: :"__native_method_#{key}", active_slot: :"__native_method_active_#{key}").freeze
        @deferred_methods[key] = @deferred_method_targets[target] = entry
      end
      def deferred_methods = @deferred_methods.values
      def fetch_deferred_method(key) = @deferred_methods.fetch(key) { raise Error, "unregistered deferred method" }
      def deferred_method_for(owner, kind, name) = @deferred_method_targets[[owner, kind, name]]

      def singleton_undef(key, owner:, name:)
        raise Error, "native registry is sealed" if @sealed
        unless key.is_a?(Symbol) && /\A[a-zA-Z_]\w*\z/.match?(key.to_s) && !@singleton_undefs.key?(key) &&
            owner.is_a?(Symbol) && /\A[A-Z]\w*(?:::[A-Z]\w*)*\z/.match?(owner.to_s) && name.is_a?(Symbol)
          raise Error, "singleton undef requires exact unique key/owner/name"
        end
        target = [owner, name].freeze
        raise Error, "duplicate singleton undef target" if @singleton_undef_targets.key?(target)
        entry = SingletonUndef.new(key: key, owner: owner, name: name, active_slot: :"__native_singleton_undef_active_#{key}").freeze
        @singleton_undefs[key] = @singleton_undef_targets[target] = entry
      end
      def singleton_undefs = @singleton_undefs.values
      def fetch_singleton_undef(key) = @singleton_undefs.fetch(key) { raise Error, "unregistered singleton undef" }
      def singleton_undef_for(owner, name) = @singleton_undef_targets[[owner, name]]

      # Source Init may install a native callback descriptor without admitting
      # execution of its allocating body. The VM class then refuses allocation.
      def unavailable_allocator(key, owner:, source_function:, callback_key:)
        raise Error, "native registry is sealed" if @sealed
        unless key.is_a?(Symbol) && /\A[a-zA-Z_]\w*\z/.match?(key.to_s) && !@unavailable_allocators.key?(key) &&
            owner.is_a?(Symbol) && /\A[A-Z]\w*(?:::[A-Z]\w*)*\z/.match?(owner.to_s) &&
            source_function.is_a?(Symbol) && /\A[a-zA-Z_]\w*\z/.match?(source_function.to_s)
          raise Error, "unavailable allocator requires exact unique key/owner/source function"
        end
        raise Error, "duplicate allocator owner" if @unavailable_allocators.values.any? { _1.owner == owner }
        raise Error, "allocator callback getter must return a native pointer" unless fetch(callback_key).result == :pointer
        @unavailable_allocators[key] = UnavailableAllocator.new(key: key, owner: owner, source_function: source_function, callback_key: callback_key,
          slot: :"__native_allocator_#{key}", active_slot: :"__native_allocator_active_#{key}").freeze
      end
      def unavailable_allocators = @unavailable_allocators.values
      def fetch_unavailable_allocator(key) = @unavailable_allocators.fetch(key) { raise Error, "unregistered unavailable allocator" }

      def managed_const(owner, name, key:, type:)
        raise Error, "native registry is sealed" if @sealed
        unless owner.is_a?(Symbol) && owner != :Object && /\A[A-Z]\w*(?:::[A-Z]\w*)*\z/.match?(owner.to_s) && name.is_a?(Symbol) && /\A[A-Z]\w*\z/.match?(name.to_s)
          raise Error, "managed constant requires exact qualified owner and constant name"
        end
        slot = :"#{owner}::#{name}"
        raise Error, "duplicate managed constant #{slot}" if @managed_consts.key?(slot)
        root = permanent_root(key, type: type)
        @managed_consts[slot] = ManagedConst.new(owner: owner, name: name, slot: slot, root: root).freeze
      end
      def managed_consts = @managed_consts.values
      def managed_const_at(slot) = @managed_consts[slot.to_sym]
      def fetch_managed_const(owner, name) = @managed_consts.fetch(:"#{owner}::#{name}") { raise Error, "unregistered managed constant" }
      def permanent_roots = @permanent_roots.values
      def fetch_permanent_root(key) = @permanent_roots.fetch(key) { raise Error, "unregistered permanent root #{key}" }

      def bind(key, library:, symbol:, arguments:, result:)
        raise Error, "native registry is sealed" if @sealed
        raise Error, "native binding key must be a Symbol" unless key.is_a?(Symbol)
        raise Error, "duplicate native binding #{key}" if @bindings.key?(key)
        raise Error, "native binding requires an owned Library" unless library.is_a?(Library)

        @bindings[key] = Signature.new(library, symbol, arguments: arguments, result: result)
      end

      def fetch(key)
        @bindings.fetch(key) { raise Error, "unregistered native binding #{key.inspect}" }
      end

      def root(key, allocate:, release:)
        raise Error, "native registry is sealed" if @sealed
        raise Error, "native root key must be an identifier Symbol" unless key.is_a?(Symbol) && /\A[a-zA-Z_]\w*\z/.match?(key.to_s)
        raise Error, "duplicate native root #{key}" if @roots.key?(key)
        allocator, destructor = fetch(allocate), fetch(release)
        unless allocator.result == :pointer && destructor.arguments == [:pointer] && destructor.result == :void
          raise Error, "native root needs pointer allocator and void(pointer) release"
        end
        unless allocator.library.equal?(destructor.library)
          raise Error, "native root allocator and release must share their owned library"
        end
        @roots[key] = Root.new(key: key, allocator: allocator, release_key: release, slot: :"__native_root_#{key}").freeze
      end

      def class_contracts = @class_contracts.dup.freeze
      def reference_methods = @reference_methods.dup.freeze
      def reference_own_methods = @reference_own_methods.dup.freeze

      def reference_instance_methods(owner, names:, own: nil)
        raise Error, "native registry is sealed" if @sealed
        raise Error, "reference method schema needs a core class Symbol" unless %i[String Array Hash IO].include?(owner)
        raise Error, "duplicate reference method schema: #{owner}" if @reference_methods.key?(owner)
        raise Error, "reference methods need literal Symbol identities" unless names.is_a?(Array) && names.all? { _1.is_a?(Symbol) }
        unless own.nil? || (own.is_a?(Array) && own.all? { _1.is_a?(Symbol) })
          raise Error, "reference own methods need literal Symbol identities"
        end
        @reference_methods[owner] = names.uniq.freeze
        @reference_own_methods[owner] = own.uniq.freeze if own
      end

      # Imported native types cannot use the ordinary Ruby allocation protocol.
      def imported_class(name, allocator: nil)
        raise Error, "native registry is sealed" if @sealed
        unless name.is_a?(Symbol) && /\A[A-Z]\w*(?:::[A-Z]\w*)*\z/.match?(name.to_s)
          raise Error, "native class needs a qualified identity Symbol"
        end
        raise Error, "duplicate native class #{name}" if @class_contracts.key?(name)
        unless allocator.nil? || allocator.is_a?(Symbol) && allocator.to_s.start_with?("__native_allocate_")
          raise Error, "native allocator needs a reserved method Symbol"
        end
        @class_contracts[name] = allocator
      end

      # Explicit C-owned arena membership, not a general allocation exemption.
      # The factory's ownership is a trusted adapter obligation; no managed
      # VALUE or pointer is admitted by this fixed native-word ABI.
      def arena_class(name, root:, allocate:, word:, check: nil, mark: nil, sweep: nil, pressure: nil)
        raise Error, "native registry is sealed" if @sealed
        owner = @roots.fetch(root) { raise Error, "unregistered arena root #{root}" }
        factory = fetch(allocate)
        unless owner.allocator.arguments.empty? && factory.arguments == [:pointer] && factory.result == :pointer &&
            factory.library.equal?(owner.allocator.library)
          raise Error, "arena factory needs pointer(pointer) from its zero-argument root's owned library"
        end
        raise Error, "arena word needs an identifier Symbol" unless word.is_a?(Symbol) && /\A[a-zA-Z_]\w*\z/.match?(word.to_s)
        unless check.nil? || check.is_a?(Symbol) && /\A__native_\w+\z/.match?(check.to_s)
          raise Error, "arena allocation check needs a reserved method Symbol"
        end
        mark_sig = sweep_sig = nil
        if mark || sweep || pressure
          raise Error, "arena reclamation requires paired mark, sweep, and pressure bindings" unless mark && sweep && pressure
          mark_sig, sweep_sig, pressure_sig = fetch(mark), fetch(sweep), fetch(pressure)
          unless mark_sig.arguments == %i[pointer pointer size_t] && mark_sig.result == :void &&
              mark_sig.library.equal?(owner.allocator.library)
            raise Error, "arena mark needs void(pointer, pointer, size_t) from its root's owned library"
          end
          unless sweep_sig.arguments == %i[pointer size_t] && sweep_sig.result == :void &&
              sweep_sig.library.equal?(owner.allocator.library)
            raise Error, "arena sweep needs void(pointer, size_t) from its root's owned library"
          end
          unless pressure_sig.arguments == [:pointer] && pressure_sig.result == :size_t &&
              pressure_sig.library.equal?(owner.allocator.library)
            raise Error, "arena pressure needs size_t(pointer) from its root's owned library"
          end
        end
        imported_class(name, allocator: :__native_allocate_from_arena)
        @arena_classes[name] = {
          root: owner, allocate: allocate, word: word, check: check,
          mark: mark_sig, sweep: sweep_sig, pressure: pressure,
        }.freeze
      end

      def arena_stage_source(name)
        contract = @arena_classes.fetch(name)
        root, allocate, word, check, pressure = contract.values_at(:root, :allocate, :word, :check, :pressure)
        pressure_source = pressure ? "  GC.start if __native_call(#{pressure.inspect}, __native_root_address(#{root.key.inspect})) != 0\n" : ""
        check_source = check ? "#{check}(__native_root_address(#{root.key.inspect}))\n" : ""
        <<~RUBY
          def __native_allocate_from_arena
            if __native_root_address(#{root.key.inspect}) == 0
              __native_root_allocate(#{root.key.inspect})
            end
          #{pressure_source}  address = __native_call(#{allocate.inspect}, __native_root_address(#{root.key.inspect}))
            #{check_source}raise "native arena allocation failed" if address == 0
            __native_word_set(#{word.inspect}, address)
          end
        RUBY
      end

      def arena_class?(name) = @arena_classes.key?(name)

      def arena_gc_contract(name)
        contract = @arena_classes[name]
        contract if contract && contract[:mark] && contract[:sweep]
      end

      def arena_sweeps
        seen = {}
        @arena_classes.values.filter_map do |contract|
          next unless contract[:sweep]
          key = [contract[:root].slot, contract[:sweep].address]
          next if seen[key]
          seen[key] = true
          { root: contract[:root], sweep: contract[:sweep] }
        end
      end

      # Explicit non-owning inline scalar payload: native words live directly on
      # the managed object with zero C heap allocation or finalization.
      def inline_class(name, allocator:, stage_source:, helpers: {}, factories: {}, initializer_source: nil)
        raise Error, "native registry is sealed" if @sealed
        unless allocator.is_a?(Symbol) && allocator.to_s.start_with?("__native_allocate_")
          raise Error, "inline native class needs a reserved allocator method Symbol"
        end
        unless stage_source.is_a?(String) && !stage_source.strip.empty?
          raise Error, "inline native class needs an explicit allocator stage source String"
        end
        unless helpers.is_a?(Hash) && helpers.all? { |k, v| k.is_a?(Symbol) && k.to_s.start_with?("__native_") && v.is_a?(String) && !v.strip.empty? }
          raise Error, "inline native helpers need reserved __native_* Symbol keys and exact source Strings"
        end
        unless factories.is_a?(Hash) && factories.all? { |k, v| k.is_a?(Symbol) && v.is_a?(String) && !v.strip.empty? }
          raise Error, "inline native factories need Symbol keys and exact canonical source Strings"
        end
        unless initializer_source.nil? || (initializer_source.is_a?(String) && !initializer_source.strip.empty?)
          raise Error, "inline native initializer_source must be a nonempty String or nil"
        end
        if helpers.any? && initializer_source.nil? && factories.empty?
          raise Error, "inline native helpers require canonical initializer_source or factories"
        end
        unless @word_layouts.key?(name)
          raise Error, "inline native class requires declared native words: #{name}"
        end
        imported_class(name, allocator: allocator)
        @inline_classes[name] = {
          allocator: allocator,
          stage_source: stage_source.dup.freeze,
          helpers: helpers.transform_values { _1.dup.freeze }.freeze,
          factories: factories.transform_values { _1.dup.freeze }.freeze,
          initializer_source: initializer_source&.dup&.freeze,
        }.freeze
      end

      def inline_stage_source(name) = @inline_classes.fetch(name).fetch(:stage_source)
      def inline_helpers(name) = @inline_classes.fetch(name).fetch(:helpers)
      def inline_factories(name) = @inline_classes.fetch(name).fetch(:factories)
      def inline_class?(name) = @inline_classes.key?(name)

      def inline_sealed_helper?(owner, method_name)
        contract = @inline_classes[owner]
        return false unless contract
        contract[:allocator] == method_name || contract[:helpers].key?(method_name)
      end

      def inline_helper_owner(method_name)
        @inline_classes.each do |owner, contract|
          return owner if contract[:allocator] == method_name || contract[:helpers].key?(method_name)
        end
        nil
      end

      def inline_helper_caller_allowed?(owner, func, defs_by_func, funcs, classes)
        contract = @inline_classes[owner]
        return false unless contract && func
        definition = defs_by_func[func]
        return false unless definition.is_a?(Prism::DefNode)
        return false if func.shadowed || func.versions&.any? || func.primary

        if func.name == :"#{owner}#initialize"
          expected = contract[:initializer_source]
          return false unless expected
          return definition.location.slice.strip == expected.strip
        end

        str = func.name.to_s
        return false unless str.include?(".")
        caller_name, method_name = str.split(".", 2)
        expected = contract[:factories][method_name.to_sym]
        return false unless expected

        klass = classes[caller_name.to_sym]
        descends = false
        while klass
          if klass.name == owner
            descends = true
            break
          end
          klass = klass.superclass
        end
        return false unless descends

        owner_func = funcs[:"#{owner}.#{method_name}"]
        return false unless owner_func && definition.equal?(defs_by_func[owner_func])
        definition.location.slice.strip == expected.strip
      end

      # An explicit compiler adapter, never a CRuby extension initializer.
      def feature(name, path:)
        raise Error, "native registry is sealed" if @sealed
        unless name.is_a?(String) && /\A(?:[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*\/)*[A-Za-z0-9_-]+\.so\z/.match?(name)
          raise Error, "native feature needs an exact relative .so name"
        end
        raise Error, "duplicate native feature #{name}" if @features.key?(name)
        raise Error, "native feature adapter needs a file path String" unless path.is_a?(String)
        canonical = File.realpath(path).freeze
        @features[name.dup.freeze] = Feature.new(path: canonical, source: File.read(canonical).freeze).freeze
      rescue SystemCallError => error
        raise Error, "native feature adapter unavailable: #{error.message}"
      end

      def feature_alias(name, of:)
        raise Error, "native registry is sealed" if @sealed
        unless name.is_a?(String) && /\A(?:[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*\/)*[A-Za-z0-9_-]+\z/.match?(name)
          raise Error, "native feature alias needs an exact relative extensionless name"
        end
        raise Error, "duplicate native feature #{name}" if @features.key?(name)
        target = @features[of] or raise Error, "native feature alias needs a registered target"
        @features[name.dup.freeze] = target
      end

      def find_feature(name) = @features[name]

      def validate_allocations(funcs, classes)
        @class_contracts.each_key do |name|
          raise Error, "native class was not declared: #{name}" unless classes[name]
        end
        classes.each_value do |klass|
          next unless klass.native_origin && inline_class?(klass.native_origin)
          if funcs.any? { _1.name == :"#{klass.name}.allocate" }
            raise Error, "native inline class allocate override is unsupported: #{klass.name}"
          end
          inline_helpers(klass.native_origin).each_key do |helper_name|
            if klass.name != klass.native_origin && klass.methods.key?(helper_name)
              raise Error, "native inline helper overridden in subclass: #{klass.name}##{helper_name}"
            end
            helper = klass.find_method(helper_name)
            if !helper || helper.name != :"#{klass.native_origin}##{helper_name}" || helper.shadowed || helper.versions&.any?
              raise Error, "native inline helper missing or mutated: #{klass.name}##{helper_name}"
            end
          end
        end
        counts = Hash.new(0)
        funcs.each do |function|
          function.all.each do |instruction|
            next unless instruction.op == :onew && (klass = instruction.args[0]).native_origin
            unbounded = arena_class?(klass.native_origin) || inline_class?(klass.native_origin)
            unless klass.native_allocator && instruction.native_allocated && (unbounded || function.name == :main && klass.name == klass.native_origin)
              raise Error, "native allocation unavailable or lifetime unproved: #{klass.name}"
            end
            counts[klass.native_origin] += 1
            raise Error, "native run-owned class has multiple allocation sites: #{klass.name}" if !unbounded && counts[klass.native_origin] > 1
            pending = unbounded ? [] : instruction.block.succs.dup
            visited = []
            until pending.empty?
              block = pending.pop
              raise Error, "native run-owned allocation occurs in a loop: #{klass.name}" if block.equal?(instruction.block)
              next if visited.include?(block)
              visited << block
              pending.concat(block.succs)
            end
            allocator = klass.find_method(klass.native_allocator)
            initializer = klass.find_method(:initialize)
            if allocator.versions&.any? || initializer&.versions&.any? || funcs.any? { |f| f.all.any? { _1.op == :seam } }
              raise Error, "native allocation with method mutation is unsupported: #{klass.name}"
            end
          end
        end
      end

      def callbacks = @callbacks.values
      def fetch_callback(key) = @callbacks.fetch(key) { raise Error, "unregistered native callback #{key.inspect}" }

      # A closed C-ABI leaf: returns one unchanged argument, never enters Ruby.
      def passthrough(key, arguments:, result:, argument: 0)
        raise Error, "native registry is sealed" if @sealed
        unless key.is_a?(Symbol) && /\A[a-zA-Z_]\w*\z/.match?(key.to_s) && !@callbacks.key?(key)
          raise Error, "native callback needs a unique identifier Symbol"
        end
        unless arguments.is_a?(Array) && (1..8).cover?(arguments.size) && arguments.all? { Signature::ARGUMENTS.include?(_1) } &&
            argument.is_a?(Integer) && argument >= 0 && argument < arguments.size && arguments[argument] == result
          raise Error, "native passthrough needs one to eight fixed words and an exactly matching return argument"
        end
        @callbacks[key] = { label: :"__native_callback:#{key}", argument: argument }.freeze
      end

      def word_layouts = @word_layouts.dup.freeze

      # Unsafe native words, not Ruby values or owned allocations.
      def words(class_name, *names)
        raise Error, "native registry is sealed" if @sealed
        unless class_name.is_a?(Symbol) && /\A[A-Z]\w*(?:::[A-Z]\w*)*\z/.match?(class_name.to_s)
          raise Error, "native words require a literal class identity"
        end
        unless names.any? && names.uniq == names && names.all? { _1.is_a?(Symbol) && /\A[a-zA-Z_]\w*\z/.match?(_1.to_s) }
          raise Error, "native words require unique identifier Symbols"
        end
        raise Error, "duplicate native word layout #{class_name}" if @word_layouts.key?(class_name)
        @word_layouts[class_name] = names.freeze
      end

      def roots = @roots.values
      def fetch_root(key) = @roots.fetch(key) { raise Error, "unregistered native root #{key.inspect}" }

      # Each signature retains its Library, which retains the actual dlopen handle.
      # No close API: a unit must never outlive its function addresses.
      def seal
        @sealed = true
        @class_contracts.freeze
        @arena_classes.freeze
        @inline_classes.freeze
        @reference_methods.freeze
        @reference_own_methods.freeze
        @features.freeze
        @callbacks.freeze
        @word_layouts.freeze
        @bindings.freeze
        @roots.freeze
        @managed_bindings.freeze
        @permanent_roots.freeze
        @managed_consts.freeze
        @unavailable_allocators.freeze
        @deferred_methods.freeze
        @deferred_method_targets.freeze
        @singleton_undefs.freeze
        @singleton_undef_targets.freeze
        freeze
      end
    end
  end
end
