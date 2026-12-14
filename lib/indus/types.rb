# Type inference, to a fixpoint across functions, then conversions.
#   :int :float :nil  a class name (Symbol)  [:arr, elem]
# Params from call sites, returns from ret sites, ivars from writes, array
# elements from fills and stores, constants from their writes. Method calls
# on objects (:mcall) are bound to a function or a field once the receiver's
# class is known.
module Indus
  module Types
    INT_NIL = -(1 << 63) # the nil of a nullable integer (:int?)
    def self.nullable(t) = t == :int ? :int? : t   # a read that may miss
    def self.narrow(t) = t == :int? ? :int : t     # used as a number: nil would have raised
    def self.join(a, b)
      return b if a.nil?
      return a if b.nil? || a == b
      return :int? if (a == :int && b == :nil) || (a == :nil && b == :int) || [a, b].sort_by(&:to_s) == %i[int int?]
      return :dyn if (a == :nil && (b == :float || b == :bool || b == :sym)) || (b == :nil && (a == :float || a == :bool || a == :sym)) # no spare bit pattern in these: tag
      return b if a == :nil
      return a if b == :nil
      return :float if (a == :int && b == :float) || (a == :float && b == :int)
      intish = ->(t) { t == :int || t == :int? || t.nil? }
      return BIG if (big?(a) && (intish.(b) || arr(b) && intish.(b[1]))) || (big?(b) && (intish.(a) || arr(a) && intish.(a[1])))
      return :dyn if (big?(a) || big?(b)) && !(arr(a) && arr(b)) # a Bignum beside a float / string / object: tagged
      return :int? if (a == :int? && b == :nil) || (a == :nil && b == :int?)
      return :strbuf if (a == :str && b == :strbuf) || (a == :strbuf && b == :str) # a string that grew a stable handle
      return [:arr, join_elem(a[1], b[1])] if arr(a) && arr(b)
      return [:cell, join(a[1], b[1])] if cell?(a) && cell?(b)
      return [:hash, join_elem(a[1], b[1]), join_elem(a[2], b[2])] if hsh(a) && hsh(b)
      # two classes meet: a closed poly set (whole program, so it is finite)
      ca, cb = classes_of(a), classes_of(b)
      return [:poly, (ca | cb).sort] if ca && cb
      # anything else meeting: a tagged scalar (see notes/29_tagged_scalars_design.md)
      return :dyn if a == :dyn || b == :dyn || dynable?(a) && dynable?(b)
      raise "type clash: #{a.inspect} vs #{b.inspect}"
    end
    # container elements keep their identity: an Integer stored next to a Float stays an Integer
    # do values of these element types share one word representation (so a container of one may be read as the other)?
    WORDS = %i[int int? bool sym nil].freeze
    def self.same_representation?(x, y)
      return true if x.nil? || y.nil? || x == y
      return false if big?(x) != big?(y) # limbs are not exposed Array elements
      return true if WORDS.include?(x) && WORDS.include?(y)
      return true if classes_of(x) && classes_of(y) # objects: pointers with a class id in the header when they meet
      return true if (x == :str || x == :strbuf) && (y == :str || y == :strbuf)
      return same_representation?(x[1], y[1]) && (arr(x) || same_representation?(x[2], y[2])) if (arr(x) || hsh(x)) && (arr(y) || hsh(y)) && x[0] == y[0]
      false
    end
    def self.join_elem(a, b)
      # An Integer and an Array in a Ruby container are distinct values, even
      # when both happen to use integer-array storage internally.
      return :dyn if (big?(a) && arr(b) && !big?(b)) || (big?(b) && arr(a) && !big?(a))
      return :dyn if (a == :int && b == :float) || (a == :float && b == :int)
      join(a, b)
    end
    # Output arrays in the original Big library contain private limb storage,
    # even when one stored value comes from an allocation and another from a call.
    def self.join_storage(f, a, b)
      if arr(a) && arr(b) && @lower&.big_limb_function?(f) &&
          ((big?(a[1]) && arr(b[1]) && [nil, :int, :int?].include?(b[1][1])) ||
           (big?(b[1]) && arr(a[1]) && [nil, :int, :int?].include?(a[1][1])))
        [:arr, join(a[1], b[1])]
      else
        join(a, b)
      end
    end
    def self.dynable?(t) = %i[int int? float str bool sym nil lambda].include?(t) || arr(t) || hsh(t) || poly?(t) || (t.is_a?(Symbol) && @classes&.[](t))
    def self.classes_of(t)
      return t[1] if poly?(t)
      [t] if t.is_a?(Symbol) && @classes[t]
    end
    def self.poly?(t) = t.is_a?(Array) && t[0] == :poly
    def self.prelude?(f) = f.name.to_s.start_with?("__") && !f.name.to_s.start_with?("__lambda") # the runtime's functions (not a user's closure)
    def self.of(f, v) = v.op == :param ? f.ptypes[f.params.index(v)] : v.ty

    # Only reachable, settled bodies have argument contracts. An uncalled native
    # method's parameters are legitimately untyped, not implicitly C integers.
    def self.validate_native(funcs, classes)
      funcs.each do |function|
        function.all.each do |instruction|
          if instruction.op == :pcall && !classes_of(of(function, instruction.args[1]))
            raise "object dispatch requires a naturally object-typed receiver in #{function.name}"
          end
          if instruction.identity_cmp && function.ptypes&.all?
            left, right = instruction.args.map { of(function, _1) }
            unless instruction.op == :cmp && classes_of(left) && (classes_of(right) || right == :nil)
              raise "Object super == identity representation unsupported: #{left.inspect}, #{right.inspect}"
            end
          end
          if (method = instruction.method_registration)
            pointer = instruction.args[1]
            while pointer.op == :nop || pointer.op == :unbox
              pointer = pointer.args[0]
            end
            unless of(function, instruction.args[1]) == :int && pointer.op == :native_call &&
                pointer.args[0].equal?(@lower.native_registry.fetch(method.callback_key))
              raise "deferred method callback must be the registered native source pointer getter"
            end
          end
          if (allocator = instruction.allocator_registration)
            pointer = instruction.args[1]
            while pointer.op == :nop || pointer.op == :unbox
              pointer = pointer.args[0]
            end
            unless of(function, instruction.args[1]) == :int && pointer.op == :native_call &&
                pointer.args[0].equal?(@lower.native_registry.fetch(allocator.callback_key))
              raise "allocator callback must be the registered native source pointer getter"
            end
          end
          if instruction.permanent_root
            expected = instruction.permanent_root.type
            actual = of(function, instruction.args[1])
            raise "permanent root value type mismatch: expected #{expected}, got #{actual.inspect}" unless actual == expected
          end
          if @lower&.native_registry&.source_values? && !%i[__source_usascii_string __str_dup __arr_dup].include?(function.name)
            copying = instruction.op == :sdup || instruction.op == :call && %i[__str_dup __arr_dup].include?(instruction.args[0].name)
            raise "copying source-initializer String/Array values unsupported" if copying
          end
          if instruction.op == :call
            callee = instruction.args[0]
            if (registry = @lower&.native_registry) && callee.cls&.native_origin && registry.inline_class?(callee.cls.native_origin)
              owner = callee.cls.native_origin
              method_name = callee.name.to_s.split("#", 2)[1]&.to_sym
              if method_name && registry.inline_helpers(owner).key?(method_name) && !registry.inline_helper_caller_allowed?(owner, function, @lower.defs_by_func, @lower.funcs, classes)
                raise Native::Error, "sealed inline native helper cannot be invoked from #{function.name}: #{method_name}"
              end
            end
            contract = Native::MANAGED_FACTORIES.values.find { _1[0] == callee.name }
            if contract && callee.name != :__rational_new2
              actual = instruction.args.drop(1).map { of(function, _1) }
              raise "source value argument contract mismatch: #{actual.inspect}" unless actual == contract[1]
            end
          end
          if instruction.op == :native_call
            instruction.args.drop(1).each do |operand|
              type = of(function, operand)
              raise "native operands must be exactly :int, got #{type.inspect} in #{function.name}" unless type == :int
            end
          elsif %i[fld_set fld_set_i].include?(instruction.op)
            owners = classes_of(of(function, instruction.args[0])) || []
            if owners.any? { classes[_1].immutable }
              unless instruction.value_initialization && instruction.op == :fld_set && of(function, instruction.args[2]) == :int
                raise "immutable canonical value mutation or non-Integer initialization unsupported"
              end
            end
            if owners.any? { |owner| classes[owner].native_words.value?(instruction.args[1]) } && of(function, instruction.args[2]) != :int
              raise "native word stores require an unboxed Integer"
            end
          end
        end
      end
      classes.each_value do |klass|
        klass.native_words.each do |word_name, ivar|
          type = ivar_type(klass.name, ivar)
          next if type.nil? || type == :int
          raise "native word #{klass.name}.#{word_name} must settle to :int, got #{type.inspect}"
        end
      end
    end

    # Readiness for irreversible representation choices, not ordinary inference.
    # A known type alone is not proof: calls, fields, elements and phis may widen.
    STABLE_TYPE_PRODUCERS = %i[const fconst sconst sconst_ro itof].freeze
    def self.provisional?(f, v)
      t = of(f, v)
      return true unless t
      return false if (@settled && @settled_epoch == @discovery_epoch) || t == :dyn
      !STABLE_TYPE_PRODUCERS.include?(v.op)
    end

    def self.assume_type(f, i, v)
      t = of(f, v)
      snapshot = t.is_a?(Array) ? Marshal.load(Marshal.dump(t)) : t
      i.assumed = [v, [:exact, snapshot]]
    end
    def self.arr(t) = t.is_a?(Array) && t[0] == :arr
    # Bignum: an int array ([sign, limbs...], lib/indus/rt/big.rb) marked so that operators
    # and printing go to __big_*. Array-shaped for everything the prelude does to it.
    BIG = [:arr, :int, :big].freeze
    def self.big?(t) = t == BIG
    # does a value of this type hold a heap pointer the collector must follow?
    def self.heap_pointer?(t)
      return true if t == :str || t == :dyn || t == :strbuf
      return true if t.is_a?(Array) && %i[arr hash poly cell].include?(t[0])
      t.is_a?(Symbol) && !!@classes&.[](t)
    end
    def self.hsh(t) = t.is_a?(Array) && t[0] == :hash
    def self.cell?(t) = t.is_a?(Array) && t[0] == :cell # a shared local: one word on the heap

    def self.reset! = (@ivars = nil; @consts = nil; @instances = nil; @instancings = nil)
    # a prelude function by name: lowered on first use, typed in the current fixpoint
    def self.fn(name)
      f = @lower.demand(name)
      discovered = false
      @lower.lowered_late!.each do |g|
        g.ptypes ||= Array.new(g.params.size)
        Passes.trivial_phis(g)
        unless @funcs_live.include?(g)
          @funcs_live << g
          discovered = true
        end
      end
      invalidate_settlement! if discovered
      f
    end

    def self.invalidate_settlement!
      @discovery_epoch = (@discovery_epoch || 0) + 1
      @settled = false
      @settled_epoch = nil
      @no_defer = false
    end

    def self.fnq(name) = @lower.funcs.key?(name) ? fn(name) : nil
    # a snapshot of the program-wide tables, to detect a seam widening a type
    # that compiled code already relies on
    def self.snapshot = Marshal.load(Marshal.dump([@ivars.to_h { |k, v| [k, v.dup] }, @consts.dup]))
    class << self; attr_accessor :standalone; end # no libc: Math goes to the Ruby libm (rt/libm.rb)

    INT_OR_NULLABLE = { int: true, int?: true }.freeze
    CELL_SKIP_OPS = %i[cell_get cell_set cell_new phi call pcall ret mcall fld_set aset hset gset].to_h { [_1, true] }.freeze
    READ_CONTAINER_OPS = %i[hval_at hkey_at aget hget apop fld_get gget].to_h { [_1, true] }.freeze
    ARITH_METHOD_NAMES = { add: :+, sub: :-, mul: :*, div: :/, mod: :% }.freeze
    PRINT_OPS = { puts_v: true, p_v: true, print_v: true }.freeze
    BIG_PRINT_OPS = { puts_v: true, p_v: true, print_v: true, to_s: true, inspect_v: true }.freeze
    ORDER_CONDS = { lt: true, le: true, gt: true, ge: true }.freeze
    EQ_CONDS = { eq: true, ne: true }.freeze
    CMP_METHOD_NAMES = { lt: :<, le: :<=, gt: :>, ge: :>=, eq: :==, ne: :== }.freeze
    ARR_SORT_BY_NAMES = { "__arr_sort_by" => true, "__arr_min_by" => true, "__arr_max_by" => true, "__arr_minmax_by" => true }.freeze
    ARR_FLAT_NAMES = { "__arr_join" => true, "__arr_flatten" => true, "__arr_flatten1" => true }.freeze
    BIG_REWRITE_OPS = %i[add sub mul div mod cmp and or xor shl shr pow].to_h { [_1, true] }.freeze
    BIG_OPERAND_TYPES = { int: true, int?: true, dyn: true, float: true }.freeze
    ARR_BIN_OPS = { add: :__arr_plus, sub: :__arr_minus, and: :__arr_and, or: :__arr_or, mul: :__arr_times }.freeze
    ALEN_APOP_OPS = { alen: true, apop: true }.freeze
    ADD_SCAT_OPS = { add: true, scat: true }.freeze
    STR_APPEND_OPS = { sappend: true, scat: true, bufappend: true, lshift_or_append: true }.freeze
    DYN_BIN_OPS = { add: true, sub: true, mul: true, div: true, cmp: true }.freeze
    SHIFT_OPS = { shl: true, shr: true }.freeze
    FRESH_STR_KEY_OPS = { sconst_ro: true, scat: true, sjoin: true, itos: true, sdup: true }.freeze
    IDX_OPS = { idx: true, idx_set: true }.freeze
    ARR_READ_WRITE_OPS = { aget: true, aset: true, alen: true, apop: true }.freeze
    AGET_ALEN_OPS = { aget: true, alen: true }.freeze
    HASH_OPS = %i[hget hset hkey hkeys hcap hkey_at hval_at].to_h { [_1, true] }.freeze
    INT_ONLY_OPS = %i[and or xor shl shr mod].to_h { [_1, true] }.freeze
    INT_SLOTS = { aget: [1].freeze, aset: [1].freeze, ssub: [1, 2].freeze, rawst8: [1, 2].freeze, rawld8: [1].freeze, seq_char: [1].freeze }.freeze
    DYN_PRINT_OPS = { puts_v: true, p_v: true, print_v: true, inspect_v: true }.freeze
    SCALAR_SOURCE_TYPES = { int: true, int?: true, float: true, sym: true, bool: true, nil: true }.freeze
    DYN_STRINGIFY_NAMES = { __dyn_inspect: true, __dyn_to_s: true }.freeze
    HASH_INSPECT_NAMES = { __hash_inspect: true, __hash_inspect_sym: true, __hash_inspect_dyn: true }.freeze
    ROUTED_ORDER_NAMES = { sort: true, min: true, max: true }.freeze
    NUM_FAMILY_TYPES = { int: true, int?: true, float: true }.freeze
    CONTAINER_ELEM_READ_OPS = { aget: true, hget: true, hval_at: true }.freeze
    CONTAINER_SET_OPS = { aset: true, hset: true }.freeze

    def self.run(funcs, classes, lower = nil)
      @classes = classes; @lower = lower || @lower
      @discovery_epoch = 0; @settled_epoch = nil; @settled = false
      # program-wide state; the resident compiler re-runs inference for one
      # function against the tables the whole program built
      @ivars ||= Hash.new { |h, k| h[k] = {} } # class name -> ivar index -> type
      classes.each_value { |k| (k.nullable_ivars || []).each { |iv| ix = k.ivars.index(iv); @ivars[k.name][ix] = join(@ivars[k.name][ix], :nil) if ix } } # @x ||= v: nil until then
      classes.each_value { |k| (k.dyn_ivars || []).each { |iv| ix = k.ivars.index(iv); @ivars[k.name][ix] = :dyn if ix } } # spare slots: dyn by decree
      classes.each_value { |k| k.native_words.each_value { |ix| @ivars[k.name][ix] = :int } }
      @consts ||= {}
      @funcs_live = funcs
      funcs.each { |f| next if f.ptypes; f.ptypes = Array.new(f.params.size); f.rtype = nil; f.ptypes[0] = self_type(f.cls) if f.cls }
      @exc_type = nil # the type of a rescued value: whatever any raise in the program raises
      @no_defer = false
      @seams = funcs.any? { |f| f.all.any? { _1.op == :seam } }
      rounds = 0
      loop do
        changed = false
        discovery_epoch = @discovery_epoch
        @phi_users_cache = {} # per round: rewrites move users
        if ENV["PDBG"] && rounds > 395
          sig = funcs.flat_map { |g| g.all.map { |i| "#{g.name}:#{i}=#{i.op}:#{i.ty.inspect}" } }
          ($stderr.puts "round #{rounds} delta: " + (sig - (@last_sig || [])).first(8).join(" | ")) if @last_sig
          @last_sig = sig
        end
        if (rounds += 1) > 400
          $stderr.puts funcs.select { |g| g.all.any? { |i| i.op == :mcall } }.map { |g| "#{g.name}: " + g.all.select { |i| i.op == :mcall }.map { |i| "#{i.args[0]} on #{of(g, i.args[1]).inspect}" }.join(", ") }.first(6) if ENV["PDBG"]
          raise "type inference does not converge (#{rounds} rounds): a rewrite keeps undoing another's work; refusing rather than looping"
        end
        mark_unused_results(funcs) if funcs.any? { _1.name == :main } # a whole-program fact; the resident compiler sees one function
        funcs.each do |pr| # method versions behind one slot: one signature for all
          next unless pr.versions
          group = [pr, *pr.versions]
          pr.params.each_index { |k| t = group.map { _1.ptypes[k] }.reduce { |a, b| join(a, b) }; group.each { |g| (g.ptypes[k] = t; changed = true) if t && g.ptypes[k] != t } }
          rt = group.map(&:rtype).reduce { |a, b| join(a, b) }
          group.each { |g| (g.rtype = rt; changed = true) if rt && g.rtype != rt }
        end
        funcs.each do |f|
          set = ->(cur, nt, &w) { (w.call(join_storage(f, cur, nt)); changed = true) if nt && join_storage(f, cur, nt) != cur }
          f.all.each do |i|
            if (original = i.nil_index) && (current = of(f, original[1][0])) && current != :nil
              i.op, i.args = original; i.ty = nil; i.assumed = nil; i.nil_index = nil
              invalidate_settlement!; changed = true; next
            end
            if (original = i.guard_narrowing) && (current = of(f, original[0])) && current != i.assumed[1][1]
              i.op = :unbox; i.args = original; i.ty = nil; i.assumed = nil; i.load_refusal = nil; i.guard_narrowing = nil
              invalidate_settlement!; changed = true; next
            end
            # A settled String index can be invalidated by later helper discovery.
            # Reopen the operation, not its proof: downstream flows widen again,
            # and every other irreversible assumption is still checked below.
            if reopen_string_index(f, i)
              invalidate_settlement!
              changed = true
              next
            end
            # a value entering a slot whose type is wider than its own: two representation
            # changes happen at the value's *origin*, so a slot never mixes representations
            # int -> Bignum coercions are inserted here, inside the fixpoint: the call names a
            # prelude function that must be lowered and typed before the fixpoint ends
            if @settled # once the operators have settled: an int operand of an add may still become a __big_add result
              each_slot(f, i) { |v, dest, set| (set.(coerce(f, i.block, i, v, dest)); changed = true) if big?(dest) && v.is_a?(Inst) && INT_OR_NULLABLE[of(f, v)] }
              if i.op == :phi && big?(i.ty)
                i.args.map! { |(pred, v)| INT_OR_NULLABLE[of(f, v)] ? (changed = true; [pred, coerce(f, pred, pred.term, v, BIG)]) : [pred, v] }
              end
            end
            # a container cell used where the container itself is wanted (a use created after the
            # parameter became a cell): load through the cell right here
            unless CELL_SKIP_OPS[i.op]
              i.args.each_with_index do |a, k|
                next unless a.is_a?(Inst) && (ct = of(f, a)) && cell?(ct) && (arr(ct[1]) || hsh(ct[1]))
                g = Inst.new(:cell_get, [a]); g.ty = ct[1]; g.block = i.block; i.block.insts.insert(i.block.insts.index(i), g)
                i.args[k] = g; changed = true
              end
            end
            if i.op == :mcall && (ct = of(f, i.args[1])) && cell?(ct) && (arr(ct[1]) || hsh(ct[1])) # a method on the container inside a cell
              g = Inst.new(:cell_get, [i.args[1]]); g.ty = ct[1]; g.block = i.block; i.block.insts.insert(i.block.insts.index(i), g)
              i.args[1] = g; changed = true
            end
            if @settled && i.op == :todyn && (vt = of(f, i.args[0])) # irreversible tag choice: the operand may widen before settle
              if widen_elements_to_dyn(f, i.args[0])
                changed = true
                next # settle the new container representation before choosing its tag
              end
              if (arr(vt) && vt[1] && vt[1] != :dyn || hsh(vt) && vt[1] && (vt[1] != :dyn || vt[2] != :dyn)) && !big?(vt)
                copy = Inst.new(:call, [fn(arr(vt) ? :__box_elems_arr : :__box_elems_hash), i.args[0]])
                copy.ty = arr(vt) ? [:arr, :dyn] : [:hash, :dyn, :dyn]
                copy.block = i.block; i.block.insts.insert(i.block.insts.index(i), copy)
                i.args[0] = copy; changed = true
                next
              end
              if vt == :dyn then i.op = :nop else i.op = :box; i.args = [i.args[0], vt] end
              i.ty = :dyn; changed = true
            end
            each_flow(f, i) do |v, dest|
              next unless v.is_a?(Inst)
              if @settled && dest == :int? && v.op == :const && v.ty == :nil then v.args[0] = INT_NIL; v.ty = :int; changed = true end # nil in a nullable int slot is the sentinel (settled: the slot might still widen to a pointer type)
              changed = true if (dest == :dyn || arr(dest) && dest[1] == :dyn || hsh(dest) && dest[2] == :dyn) && widen_elements_to_dyn(f, v, dest)
              # a typed container entering a tagged slot it does not own (an element read out of
              # another container): the tag promises tagged elements, so a copy that has them goes
              # instead. Inserted here, during typing, so the copier is typed like any other call.
              dyn_shaped = dest == :dyn || (arr(dest) && dest[1] == :dyn) || (hsh(dest) && dest[1] == :dyn && dest[2] == :dyn)
              # BIG's array shape is a private limb representation, not an
              # exposed container. Copying it both corrupts the tag and makes
              # the copier's dyn argument demand another copy every round.
              if dyn_shaped && (vt = of(f, v)).is_a?(Array) && !big?(vt) &&
                 READ_CONTAINER_OPS[v.op] &&
                 (arr(vt) && vt[1] && vt[1] != :dyn || hsh(vt) && vt[1] && (vt[1] != :dyn || vt[2] != :dyn))
                next unless @settled && !provisional?(f, v)
                cp = Inst.new(:call, [fn(arr(vt) ? :__box_elems_arr : :__box_elems_hash), v])
                assume_type(f, cp, v)
                cp.ty = arr(vt) ? [:arr, :dyn] : [:hash, :dyn, :dyn]
                cp.block = i.block; i.block.insts.insert(i.block.insts.index(i), cp)
                swap_operand(i, v, cp); changed = true
              end
              changed = true if dest == :strbuf && of(f, v) == :str && make_cell(f, v, i)
            end
            if i.op == :raise && (t = of(f, i.args[0])) && join(@exc_type, t) != @exc_type then @exc_type = join(@exc_type, t); changed = true end
            bind(f, i) if i.op == :mcall
            if i.op == :call && !i.super_call && (c = i.args[0]).cls && poly?(pt = of(f, i.args[1])) && !c.name.to_s.end_with?("#initialize")
              # bound to one class while the receiver was that class; it has since widened to a set --
              # unless every class in the set resolves to this very function (then the call stands)
              mn = c.name.to_s.split("#").last.sub(/'+\z/, "").to_sym
              same = pt[1].all? { |cn| @classes[cn] && (kind, payload = resolve(@classes[cn], mn, i.args.size - 2, allow_missing: true); kind == :call && payload.equal?(c)) }
              unless same then i.op = :mcall; i.args = [mn, *i.args[1..]]; bind(f, i); changed = true end
            end
            if @settled && i.op == :call && i.args[0].name.to_s.sub(/\$.*/, "") == "__arr_eql_p" &&
               arr(lt = of(f, i.args[1])) && arr(rt = of(f, i.args[2])) &&
               ([lt[1], rt[1]] == [:int, :float] || [lt[1], rt[1]] == [:float, :int])
              i.args[0] = fn(:__arr_eql_unlike_numeric); i.ty = nil; i.bound_to = nil; changed = true
            end
            if @settled && i.op == :call && i.args[0].name.to_s.sub(/\$.*/, "") == "__arr_sum" && of(f, i.args[1]) == [:arr, :float]
              i.args[0] = fn(:__arr_sum_f); i.ty = nil; i.bound_to = nil; changed = true
            end
            if i.op == :call && i.args[0].name == :__arr_inspect && of(f, i.args[1]) == :dyn # the array became a tagged value: inspect by tag
              i.args[0] = fn(:__dyn_inspect); changed = true
            end
            if i.op == :call && generic?(i.args[0]) && clashes?(i.args[0], i.args[1..].map { of(f, _1) })
              # another caller already shaped this prelude generic: this call gets its own copy
              # (before infer, so the call's type never sees the other instance's result)
              i.args[0] = instance_for(i.args[0], i.args[1..].map { of(f, _1) }, funcs); changed = true
            end
            # `s << v` where s is a parameter (or loop-carried from one): the caller must see the
            # growth, so the value becomes a stable handle (:strbuf, notes/32). The cell is one
            # word holding the current string; appends write through it, reads load through it.
            if i.op == :lshift_or_append && of(f, i.args[0]) == :str && (ao = alias_origin(i.args[0]))
              make_cell(f, ao, i); changed = true
            end
            if i.op == :lshift_or_append && of(f, i.args[0]) == :strbuf then i.op = :bufappend; i.ty = :strbuf; bufferize(f, i); changed = true end
            if i.op == :call # an argument flowing into a :strbuf parameter is made a stable handle at its origin
              callee = i.args[0]
              i.args[1..].each_with_index do |v, k|
                next unless callee.ptypes[k] == :strbuf && of(f, v) == :str
                make_cell(f, v, i); changed = true
              end
            end
            # growth of an array through a parameter (push, insert at the end) must be seen by the
            # caller: the parameter becomes a cell holding the array (notes/53), the caller wraps
            # its array in a cell at the origin, and both sides read and write through it
            if (i.op == :aset && arr(of(f, i.args[0])) && i.args[1].op == :alen || i.op == :lshift_or_append && arr(of(f, i.args[0])) || i.op == :hset && hsh(of(f, i.args[0]))) && !prelude?(f) && (p = param_origin(f, i.args[0]))
              arr_cell_param(f, p); changed = true # a hash store may rehash into a new handle: the same treatment
            end
            if i.op == :call && !generic?(i.args[0]) # an argument flowing into an array-cell parameter is made a cell at its origin
              callee = i.args[0]
              i.args[1..].each_with_index do |v, k|
                next unless (pt = callee.ptypes[k]) && cell?(pt) && (arr(pt[1]) || hsh(pt[1]))
                if arr(of(f, v)) || hsh(of(f, v)) then make_arr_cell(f, v, i); changed = true
                elsif (vt = of(f, v)) && cell?(vt) && join(vt, pt) != vt # what the callee stores comes back to the caller's cell
                  nt = join(vt, pt)
                  v.op == :param ? f.ptypes[f.params.index(v)] = nt : v.ty = nt
                  changed = true
                end
              end
            end
            if (nm = ARITH_METHOD_NAMES[i.op]) && (cs0 = classes_of(of(f, i.args[0]))) && cs0.any? { @classes[_1].find_method(nm) } && (@settled || i.args[0].op != :fld_get) # obj + v: the class's own operator (the lowering guessed arithmetic); a set with no such operator may still widen to dyn (a field every class stores self into): wait
              i.op = :mcall; i.args = [nm, *i.args]; i.ty = nil; bind(f, i); changed = true
            end
            if i.op == :lshift_or_append && classes_of(of(f, i.args[0])) # obj << v: the class's own <<
              i.op = :mcall; i.args = [:<<, *i.args]; i.ty = nil; bind(f, i); changed = true
            end
            if i.op == :lshift_or_append && big?(of(f, i.args[0])) then i.op = :shl; changed = true; next end # a Bignum shift
            if i.op == :lshift_or_append && arr(of(f, i.args[0])) # a << v on an array is push: aset at the length
              raise "#{f.name}: `<<` on parameter #{i.args[0]} would not be seen by the caller after growth; not supported yet" if i.args[0].op == :param
              len = Inst.new(:alen, [i.args[0]]); len.ty = :int; len.block = i.block
              i.block.insts.insert(i.block.insts.index(i), len)
              i.op = :aset; i.args = [i.args[0], len, i.args[1]]; changed = true
            end
            dsend(f, i) if i.op == :dsend
            float_print(f, i) if PRINT_OPS[i.op] && of(f, i.args[0]) == :float && !provisional?(f, i.args[0]) # inferred values wait; explicit stable producers may commit early
            if BIG_PRINT_OPS[i.op] && big?(of(f, i.args[0])) # Bignum prints through the prelude (p/inspect: the digits, unquoted)
              c = Inst.new(:call, [fn(:__big_to_s), i.args[0]]); c.ty = :str; c.block = i.block
              i.block.insts.insert(i.block.insts.index(i), c)
              case i.op
              when :to_s, :inspect_v then i.op = :nop; i.args = [c]; i.ty = :str
              when :p_v then i.op = :puts_str; i.args = [c]
              else i.args = [c] end
              changed = true
            end
            if i.op == :eputs_v && (t = of(f, i.args[0])) # $stderr.puts: make it a string, then write to fd 2
              c = case t
                  when :str then i.args[0]
                  when :float then Inst.new(:call, [fn(:__float_to_s), i.args[0]])
                  when :int, :int? then Inst.new(:itos, [i.args[0]])
                  when :dyn then Inst.new(:call, [fn(:__dyn_to_s), i.args[0]])
                  else raise "$stderr.puts of #{t.inspect}"
                  end
              unless c.equal?(i.args[0]) then c.ty = :str; c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c) end
              i.op = :eputs_str; i.args = [c]
            end
            # printing/inspecting by type is irreversible, so it waits for the types to settle (below)
            if i.op == :cmp && !i.identity_cmp && !i.dyn_split && (t0 = of(f, i.args[0])) && (t0.is_a?(Symbol) && @classes[t0] || poly?(t0)) && (@settled || i.args[0].op != :fld_get) # a field read may still widen to dyn (`@v = self` from every class): wait for settle
              # comparing objects: an ordering is the class's own operator (Comparable from the prelude,
              # or user-defined); == / != too when the class defines ==, else identity
              has_eq = (classes_of(t0) || []).any? { @classes[_1].find_method(:==) }
              has_eq = false if i.args[1].op == :const && i.args[1].ty == :nil # x == nil / x.nil?: identity against nil, never the class's ==
              if ORDER_CONDS[i.cond] || has_eq && EQ_CONDS[i.cond]
                neg = i.cond == :ne
                if EQ_CONDS[i.cond] && i.args[0].op != :onew && !i.dyn_split # the object slot may hold nil: nil == x is identity, else the class's ==
                  a0, a1 = i.args
                  i.dyn_split = true
                  ph = split_on_nil(f, i, a0, nil) { |ob| c = Inst.new(:cmp, [a0, a1], :eq); c.ty = :bool; c.block = ob; c.dyn_split = true; ob.insts << c; c } # identity in the nil arm (not rewritten again)
                  ph.ty = :bool
                end
                i.op = :mcall; i.args = [CMP_METHOD_NAMES.fetch(i.cond), *i.args]; i.cond = nil; bind(f, i); changed = true
                if neg # a != b is !(a == b)
                  c = Inst.new(i.op, i.args.dup); c.ty = :bool; c.block = i.block; c.cond = i.cond; i.block.insts.insert(i.block.insts.index(i), c)
                  z = Inst.new(:const, [0]); z.ty = :int; z.block = i.block; i.block.insts.insert(i.block.insts.index(i), z)
                  i.op = :cmp; i.args = [c, z]; i.cond = :eq
                end
              end
            end
            if i.op == :cmp && arr(of(f, i.args[0])) && arr(of(f, i.args[1])) && ORDER_CONDS[i.cond] # arrays order lexicographically
              c = Inst.new(:call, [fn(:__arr_cmp), *i.args]); c.ty = :int; c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c)
              z = Inst.new(:const, [0]); z.ty = :int; z.block = i.block; i.block.insts.insert(i.block.insts.index(i), z)
              i.args = [c, z]; changed = true
            end
            if i.op == :call && i.args[0].is_a?(Func) && ARR_SORT_BY_NAMES[i.args[0].name.to_s.sub(/\$.*/, "")] && i.args.size == 3 && (kt = of(f, i.args[2])) && arr(kt) && kt[1] == :sym && !i.args[2].keyed_by_name
              # keys that are Symbols order by name
              c = Inst.new(:call, [fn(:__arr_sym_names), i.args[2]]); c.ty = [:arr, :str]; c.keyed_by_name = true; c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c)
              i.args[2] = c; changed = true
            end
            if i.op == :pcall && (jt = of(f, i)) && (jt == :int? || jt == :dyn || jt == :float || jt == :str) # the arms agree on one result representation: an arm returning nil / an int takes the join's (the sentinel, a box)
              i.args[0].each { |(_, kd, pl)| next unless kd == :call && pl.rtype && pl.rtype != jt && (%i[nil int].include?(pl.rtype) || jt == :dyn); pl.rtype = jt; changed = true }
            end
            if i.op == :call && i.splice_vals && (vt = of(f, i.args[4])) && !arr(vt) && vt != :dyn # a[i, n] = scalar: the one value as the replacement list
              one = Inst.new(:const, [1]); one.ty = :int; one.block = i.block; i.block.insts.insert(i.block.insts.index(i), one)
              z = Inst.new(:const, [0]); z.ty = :int; z.block = i.block; i.block.insts.insert(i.block.insts.index(i), z)
              nl = Inst.new(:const, [0]); nl.ty = :nil; nl.block = i.block; i.block.insts.insert(i.block.insts.index(i), nl)
              a1 = Inst.new(:anew, [one, nl]); a1.block = i.block; i.block.insts.insert(i.block.insts.index(i), a1)
              st = Inst.new(:aset, [a1, z, i.args[4]]); st.block = i.block; i.block.insts.insert(i.block.insts.index(i), st)
              i.args[4] = st; i.splice_vals = false; changed = true
            end
            if @settled && i.op == :call && i.args[0].is_a?(Func) && ARR_FLAT_NAMES[i.args[0].name.to_s.sub(/\$.*/, "")] && (at = of(f, i.args[1])) && arr(at) && arr(at[1]) && at[1][1] != :dyn && !(i.args[1].is_a?(Inst) && mixed_literal?(i.args[1]))
              # a typed nested array into flatten/join: flatten its typed levels first (the prelude's versions see tagged elements)
              c = Inst.new(:call, [fn(:__arr_flat1_typed), i.args[1]]); c.ty = nil; c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c)
              i.args[1] = c; changed = true
            end
            if i.op == :cmp && hsh(of(f, i.args[0])) && hsh(of(f, i.args[1])) && EQ_CONDS[i.cond] && !i.args[0].equal?(i.args[1]) # Hash#==: same keys, equal values
              l, r = i.args
              c = Inst.new(:call, [fn(:__hash_eq), l, r]); c.ty = :bool; c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c)
              z = Inst.new(:const, [0]); z.ty = :int; z.block = i.block; i.block.insts.insert(i.block.insts.index(i), z)
              i.args = [c, z]; i.cond = i.cond == :eq ? :ne : :eq; changed = true
            end
            if i.op == :cmp && arr(of(f, i.args[0])) && arr(of(f, i.args[1])) && EQ_CONDS[i.cond] # Array#== is elementwise
              l, r = i.args; fn = fn(:__arr_eq)
              c = Inst.new(:call, [fn, l, r]); c.ty = :bool; c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c)
              z = Inst.new(:const, [0]); z.ty = :int; z.block = i.block; i.block.insts.insert(i.block.insts.index(i), z)
              i.args = [c, z]; i.cond = i.cond == :eq ? :ne : :eq; changed = true # (a == b) is (eq_result != 0)
            end
            if BIG_REWRITE_OPS[i.op] && (big?(of(f, i.args[0])) || big?(of(f, i.args[1]))) && !@no_big_rewrite && i.args.all? { |a| (ta = of(f, a)) && (big?(ta) || BIG_OPERAND_TYPES[ta]) } # both operands typed and liftable
              big_op(f, i); changed = true
            end
            # 2**64 / 10**20: an integer power whose value cannot be 64-bit (both operands literal) is a Bignum
            if i.op == :pow && i.args.all? { _1.op == :const && _1.args[0].is_a?(Integer) } && i.args[1].args[0] >= 0 && (i.args[0].args[0] ** i.args[1].args[0]).then { |v| v > 2**62 || v < -2**62 } && !@no_big_rewrite
              big_op(f, i); changed = true
            end
            if (arr_fn = ARR_BIN_OPS[i.op]) && arr(of(f, i.args[0])) && !big?(of(f, i.args[0])) && !(i.op == :mul && of(f, i.args[1]).nil?) # a + b, a - b, a & b, a | b, a * n on arrays (a * x waits for x's type: a count or a join separator)
              fnm = i.op == :mul && of(f, i.args[1]) == :str ? :__arr_join : arr_fn
              fn = fn(fnm); i.op = :call; i.args = [fn, *i.args]; i.ty = nil; changed = true
            end
            if @settled && i.op == :is_sym && ((t = of(f, i.args[0])) || true) then i.op = :const; i.args = [t == :sym ? 1 : 0]; i.ty = :bool; changed = true end
            # is_dyn folds early for kinds that cannot still widen into :dyn (strings, containers, objects,
            # dyn itself); an integer-ish operand may yet become tagged, so it waits for the settled round
            # is_dyn folds to true as soon as the operand is :dyn (a type that never narrows); false only once
            # settled. A branch on the folded test is cut right away, so the dead arm's calls shape nothing.
            if i.op == :is_arr && (t = of(f, i.args[0]))
              i.op = :const; i.args = [arr(t) ? 1 : 0]; i.ty = :bool; changed = true
              fold_branches_on(f, i); next
            end
            if i.op == :is_dyn && ((t = of(f, i.args[0])) == :dyn || @settled)
              i.op = :const; i.args = [t == :dyn ? 1 : 0]; i.ty = :bool; changed = true
              fold_branches_on(f, i); next
            end
            if false then i.op = :const; i.args = [t == :dyn ? 1 : 0]; i.ty = :bool; changed = true end
            if i.op == :to_f && of(f, i.args[0]) == :str then i.op = :call; i.args = [fn(:__str_to_f), i.args[0]]; i.ty = :float; changed = true end # "3.5".to_f
            if i.op == :to_f && big?(of(f, i.args[0])) then i.op = :call; i.args = [fn(:__big_to_f), i.args[0]]; i.ty = :float; changed = true end # a Bignum's float
            if i.op == :mul && of(f, i.args[0]) == :str && !provisional?(f, i.args[0]) # literal strings are stable; inferred strings wait
              assume_type(f, i, i.args[0])
              fn = fn(:__str_times); i.op = :call; i.args = [fn, *i.args]; i.ty = :str; changed = true
            end
            if true # by-type rewrites: the dyn-driven ones run as soon as a :dyn appears (dyn never narrows); the scalar-driven ones wait for @settled
              if @settled && ALEN_APOP_OPS[i.op] && classes_of(of(f, i.args[0])) # length/pop guessed builtin at lowering on what is an object: the class's method
                nm = i.op == :alen ? :length : :pop
                nm = :size if nm == :length && !classes_of(of(f, i.args[0])).any? { @classes[_1].find_method(:length) || @classes[_1].find_reader(:length) }
                i.op = :mcall; i.args = [nm, i.args[0]]; i.ty = nil; bind(f, i); changed = true
              end
              if i.op == :alen && of(f, i.args[0]) == :dyn # length of a tagged value: by tag
                i.op = :call; i.args = [fn(:__dyn_length), i.args[0]]; i.ty = :int; changed = true
              end
              if @settled && PRINT_OPS[i.op] && (t = of(f, i.args[0])) && (arr(t) || hsh(t)) # p arr -> inspect; puts arr -> one element per line
                if i.op == :puts_v && arr(t)
                  i.op = :call; i.args = [fn(:__arr_puts), i.args[0]]; changed = true; next
                end
                name = arr(t) ? :__arr_inspect : t[1] == :sym ? :__hash_inspect_sym : t[1] == :dyn ? :__hash_inspect_dyn : :__hash_inspect
                c = Inst.new(:call, [fn(name), i.args[0]]); c.ty = :str; c.block = i.block
                i.block.insts.insert(i.block.insts.index(i), c); i.args = [c]; i.op = i.op == :print_v ? :print_str : :puts_str; changed = true
              end
              if @settled && i.op == :p_v && of(f, i.args[0]) == :str # p "s": String#inspect, escapes included
                c = Inst.new(:call, [fn(:__quote), i.args[0]]); c.ty = :str; c.block = i.block
                i.block.insts.insert(i.block.insts.index(i), c); i.args = [c]; i.op = :puts_str; changed = true
              end
              if @settled && PRINT_OPS[i.op] && (t = of(f, i.args[0])) && (classes_of(t)) # puts obj: its to_s (or "#<Klass>")
                cs = classes_of(t)
                want = i.op == :p_v && cs.any? { @classes[_1].find_method(:inspect) } ? :inspect : :to_s # p obj: its inspect when it has one
                if cs.any? { @classes[_1].find_method(want) }
                  v = i.args[0]
                  if v.op == :onew # certainly an object
                    c = Inst.new(:mcall, [want, v]); c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c); bind(f, c)
                  else # the slot may hold nil (the 0 word): "nil", else the object's own method
                    c = split_on_nil(f, i, v, i.op == :p_v ? "nil" : "") { |ob| m = Inst.new(:mcall, [want, v]); m.block = ob; ob.insts << m; bind(f, m); m } # puts nil is a blank line
                  end
                else
                  v = i.args[0]
                  c = split_on_nil(f, i, v, i.op == :p_v ? "nil" : "") do |ob|
                    text = Inst.new(:sconst, ["#<#{cs.first}>"]); text.ty = :str; text.block = ob; ob.insts << text; text
                  end
                end
                i.args = [c]; i.op = i.op == :print_v ? :print_str : :puts_str; changed = true
              end
              if i.op == :respond_to_q && (t = of(f, i.args[0])) && @settled
                nm = i.args[1]
                has = ->(cn) { k = @classes[cn]; k && (k.find_method(nm) || k.find_reader(nm) || k.find_writer(nm)) && !k.hidden&.[](nm) }
                builtin = ->(fam) { prelude_method(fam, nm, 0) || prelude_method(fam, nm, 1) || %i[to_s inspect class nil? == != hash size length dup clone freeze frozen? is_a? kind_of? instance_of? respond_to? send object_id equal? eql? tap then itself].include?(nm) ||
                                    (fam == "num" && %i[+ - * / % ** <=> < <= > >= & | ^ ~ << >> -@ +@ [] abs to_i to_f to_s zero? succ pred times upto downto step div divmod fdiv floor ceil round truncate coerce integer? even? odd? chr ord digits pow gcd lcm].include?(nm)) ||
                                    (fam == "str" && %i[+ * % <=> == =~ [] []= << length size upcase downcase].include?(nm)) || (fam == "arr" && %i[+ - * & | <=> == [] []= << length size each map].include?(nm)) || (fam == "hash" && %i[[] []= == each map keys values].include?(nm)) }
                if (cs = classes_of(t))
                  yes = cs.select { has.(_1) }
                  if cs.size == 1 && yes.empty? && (rtm = @classes[cs[0]]&.find_method(:respond_to_missing?)) # the class decides at run time
                    sc = sym_const(i, nm); fc = Inst.new(:const, [0]); fc.ty = :bool; fc.block = i.block; i.block.insts.insert(i.block.insts.index(i), fc)
                    i.op = :call; i.args = [rtm, i.args[0], sc, fc]; i.ty = :bool; changed = true; next
                  end
                  if yes.empty? then i.op = :const; i.args = [0]; i.ty = :bool
                  elsif yes.size == cs.size then i.op = :const; i.args = [1]; i.ty = :bool
                  else i.op = :isa_tags; i.args = [i.args[0], yes.map { @classes[_1].id }]; i.ty = :bool end
                elsif t == :dyn # by tag: a user object answers by class id, a builtin by its family's helpers
                  ids = @classes.values.select { |k| k.tagged && has.(k.name) }.map(&:id)
                  fams = { 2 => "str", 4 => "arr", 6 => "hash" }.select { |_, fm| builtin.(fm) }.keys
                  fams << 1 if builtin.("num")
                  c1 = Inst.new(:const, [0]); c1.ty = :int; c1.block = i.block; i.block.insts.insert(i.block.insts.index(i), c1) # placeholder kept simple: refuse on mixed answers
                  raise "respond_to?(:#{nm}) on a tagged value: not supported" if !ids.empty? || !fams.empty? && fams.size != 4
                  i.op = :const; i.args = [fams.empty? ? 0 : 1]; i.ty = :bool
                else
                  fm = t == :str ? "str" : arr(t) ? "arr" : hsh(t) ? "hash" : %i[int float int?].include?(t) ? "num" : t == :sym ? "sym" : t == :nil ? "nil" : t == :bool ? "bool" : nil
                  common = %i[to_s inspect class nil? == != hash dup clone freeze frozen? is_a? kind_of? instance_of? respond_to? send object_id equal? eql? tap then itself methods instance_variables display === =~ !~ instance_variable_get instance_variable_set].include?(nm)
                  extra = (fm == "sym" && %i[to_sym to_proc length size upcase downcase capitalize succ <=> [] start_with? end_with? empty?].include?(nm)) ||
                          (fm == "nil" && %i[to_a to_i to_f to_h & | ^].include?(nm)) || (fm == "bool" && %i[& | ^ !].include?(nm))
                  i.op = :const; i.args = [common || extra || (fm && builtin.(fm)) ? 1 : 0]; i.ty = :bool
                end
                changed = true
              end
              if i.op == :raise_any && (t = of(f, i.args[0])) && (t == :str || classes_of(t) || t == :dyn)
                raise "#{f.name}: raise of a value that may be a String or an exception object (tagged): not supported" if t == :dyn
                if t == :str # raise "message": a RuntimeError around it
                  k = @classes[:RuntimeError]; o = Inst.new(:onew, [k]); o.ty = :RuntimeError; o.block = i.block; i.block.insts.insert(i.block.insts.index(i), o)
                  c = Inst.new(:call, [k.find_method(:initialize), o, i.args[0]]); c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c)
                  old = i.args[0]; i.args = [o]
                  i.block.insts.each { |u| u.args[1] = o if u.op == :call && u.args[0].name == :__uncaught && u.args[1].equal?(old) } # the fall-through report takes the object too
                end
                i.op = :raise; changed = true
              end
              if ARITH_METHOD_NAMES[i.op] && numeric_coerce(f, i) then changed = true end # 5 + obj with obj.coerce: the protocol (before settle: the result's type changes)
              if ADD_SCAT_OPS[i.op] && of(f, i.args[0]) == :str && (cs = classes_of(of(f, i.args[1]))) # "s" + obj: obj.to_str, else TypeError
                if cs.all? { @classes[_1].find_method(:to_str) }
                  c = Inst.new(:mcall, [:to_str, i.args[1]]); c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c); bind(f, c)
                  i.args[1] = c; i.op = :scat; i.ty = :str; changed = true
                elsif @settled
                  w = Inst.new(:sconst, [cs.size == 1 ? cs[0].to_s : "Object"]); w.ty = :str; w.block = i.block; i.block.insts.insert(i.block.insts.index(i), w)
                  i.op = :call; i.args = [fn(:__raise_no_implicit), w]; i.ty = :str; changed = true
                end
              end
              if @settled && ARITH_METHOD_NAMES[i.op] && coerce_error(f, i) then changed = true end # 1.5 + "s": TypeError at run time
              if @settled && PRINT_OPS[i.op] && of(f, i.args[0]) == :sym # puts :a -> "a"; p :a -> ":a"
                c = Inst.new(:call, [fn(i.op == :p_v ? :__sym_inspect : :__sym_name), i.args[0]]); c.ty = :str; c.block = i.block
                i.block.insts.insert(i.block.insts.index(i), c); i.args = [c]; i.op = i.op == :print_v ? :print_str : :puts_str; changed = true
              end
              if @settled && i.op == :to_s && (t = of(f, i.args[0])) # to_s by type; a prelude call must be made here, so it gets typed
                case t
                when :sym then i.op = :call; i.args = [fn(:__sym_name), i.args[0]]; i.ty = :str; changed = true
                when :str then i.op = :str_or_empty; i.ty = :str; changed = true # a nil in a String slot (the 0 word) has to_s ""
                when :float then i.op = :call; i.args = [fn(:__float_to_s), i.args[0]]; i.ty = :str; changed = true
                when :bool then i.op = :bool_to_s; changed = true
                when :dyn
                  users = boxed_user_classes.select { |k| k.find_method(:to_s) }
                  if users.any? && !i.dyn_split # a user object's own to_s may be behind the tag
                    v = i.args[0]
                    split_dyn_object(f, i, v, users) { |un, ib| m = Inst.new(:mcall, [:to_s, un]); m.block = ib; ib.insts << m; m }
                    i.op = :call; i.args = [fn(:__dyn_to_s), v]; i.ty = :str; changed = true
                  else i.op = :call; i.args = [fn(:__dyn_to_s), i.args[0]]; i.ty = :str; changed = true end
                else
                  if (cs = classes_of(t)) && cs.any? { @classes[_1].find_method(:to_s) }
                    # Object conversions can discover calls and widen shared fields.
                    # Bind them inside the fixpoint, not in final strings().
                    i.op = :mcall; i.args = [:to_s, i.args[0]]; i.ty = nil
                    bind(f, i); changed = true
                  end
                end
              end
              if STR_APPEND_OPS[i.op] && of(f, i.args[1]) == :dyn && of(f, i.args[0]) != :dyn # must be a String at run time (a dyn receiver decides at run time)
                c = Inst.new(:call, [fn(:__dyn_str), i.args[1]]); c.ty = :str; c.block = i.block
                i.block.insts.insert(i.block.insts.index(i), c); i.args[1] = c; changed = true
              end
              if i.op == :mod && of(f, i.args[0]) == :str # "fmt" % args where the receiver's type was not known at lowering: format
                a = i.args[1]; at = of(f, a)
                unless arr(at) # a single argument: as a one-element tagged list
                  next unless at # wait for its type
                  arr1 = Inst.new(:anew, [(one = Inst.new(:const, [1]); one.ty = :int; one.block = i.block; i.block.insts.insert(i.block.insts.index(i), one); one), (z = Inst.new(:const, [0]); z.ty = :nil; z.block = i.block; i.block.insts.insert(i.block.insts.index(i), z); z)])
                  arr1.ty = [:arr, :dyn]; arr1.block = i.block; i.block.insts.insert(i.block.insts.index(i), arr1)
                  zero = Inst.new(:const, [0]); zero.ty = :int; zero.block = i.block; i.block.insts.insert(i.block.insts.index(i), zero)
                  st = Inst.new(:aset, [arr1, zero, a]); st.ty = [:arr, :dyn]; st.block = i.block; i.block.insts.insert(i.block.insts.index(i), st)
                  a = st
                end
                i.op = :call; i.args = [fn(:__format), i.args[0], a]; i.ty = :str; changed = true; next
              end
              if @settled && i.op == :cmp && i.routed == :logical_not && of(f, i.args[0]) == :dyn
                c = Inst.new(:call, [fn(:__dyn_truthy), i.args[0]]); c.ty = :bool; c.block = i.block
                i.block.insts.insert(i.block.insts.index(i), c); i.args[0] = c; i.routed = nil; changed = true
              end
              if DYN_BIN_OPS[i.op] && i.routed != :logical_not && (of(f, i.args[0]) == :dyn || of(f, i.args[1]) == :dyn)
                dyn_op(f, i)
              end
              # a shift whose count is not known to be in range (negative counts shift the other way; a left shift past 63 bits
              # is a Bignum in Ruby): the helper decides at run time. The library (`__*`) shifts are written in range.
              if SHIFT_OPS[i.op] && !i.raw_shift && !f.name.to_s.start_with?("__") && of(f, i.args[0]) == :int && of(f, i.args[1]) == :int
                n = i.args[1]
                safe_count = n.op == :const && n.args[0].is_a?(Integer) && (0...63).cover?(n.args[0])
                safe = safe_count && (i.op == :shr || i.args[0].op == :const && i.args[0].args[0].is_a?(Integer) && (i.args[0].args[0] << n.args[0]).bit_length < 63 || i.args[0].op == :and && i.args[0].args[1].op == :const && (i.args[0].args[1].args[0].bit_length + n.args[0]) < 63)
                unless safe
                  i.args = [fn(i.op == :shl ? :__int_shl : :__int_shr), *i.args]; i.op = :call; i.ty = :int; changed = true
                end
              end
              if i.op == :unbox && @settled && (ut = of(f, i.args[0])) && ut != :dyn && !poly?(ut) # a guard narrowed a value that was never tagged (an int? to Integer): the value itself
                wanted = i.args[1]
                compatible = ut == wanted || ut == :int? && wanted == :int ||
                  ut == :strbuf && wanted == :str || arr(ut) && arr(wanted) && !big?(ut) && !big?(wanted) ||
                  hsh(ut) && hsh(wanted) || classes_of(ut) && classes_of(wanted) &&
                  classes_of(ut).all? { |name| classes_of(wanted).any? { ancestor?(@classes[name], _1) } }
                if compatible
                  i.op = :nop; i.args = [i.args[0]]; i.ty = ut == :int? && wanted == :int ? :int : ut
                else
                  i.guard_narrowing = i.args.dup
                  assume_type(f, i, i.args[0])
                  message = "incompatible type guard narrowing #{ut.inspect} to #{wanted.inspect}: not supported"
                  string = Inst.new(:sconst, [message]); string.ty = :str; string.block = i.block
                  i.block.insts.insert(i.block.insts.index(i), string)
                  i.op = :call; i.args = [fn(:__raise_type_error), string]; i.ty = nil
                  i.load_refusal = message
                end
                changed = true
              end
              if @settled && i.op == :hset && of(f, i.args[1]) == :str && !i.key_copied && !FRESH_STR_KEY_OPS[i.args[1].op] && !(i.args[1].op == :call && i.args[1].args[0].returns_fresh) # a String key: Ruby stores a frozen copy, so a later mutation of the variable does not reach the key
                d = Inst.new(:sdup, [i.args[1]]); d.ty = :str; d.block = i.block; i.block.insts.insert(i.block.insts.index(i), d)
                i.args[1] = d; i.key_copied = true; changed = true
              end
              if @settled && i.op == :gget && !@consts.key?(i.args[0]) && i.args[0].to_s !~ /[$@]/ && !(f.name == :main && !i.block.name.to_s.start_with?("handler", "rescue", "then", "else", "merge", "body"))
                # an undefined constant read inside a method or a branch: Ruby's NameError when (if) it runs (a spec probes exactly this); straight-line main stays a refusal
                nm = Inst.new(:sconst, ["uninitialized constant #{i.args[0].to_s.split('::').last}"]); nm.ty = :str; nm.block = i.block; i.block.insts.insert(i.block.insts.index(i), nm)
                i.op = :call; i.args = [fn(:__raise_name_error), nm]; i.ty = :nil; changed = true
              end
              if i.op == :to_i && i.strict && of(f, i.args[0]) == :str # Kernel#Integer(str): strict parse, ArgumentError on junk
                i.op = :call; i.args = [fn(:__kernel_integer), i.args[0]]; i.ty = :int; changed = true
              end
              if i.op == :lshift_or_append && of(f, i.args[0]) == :dyn && @settled # v << x on a dynamic receiver: decided at run time
                # the result must land back in the receiver's home (a local, ivar, element store); an append whose result nobody
                # keeps (`h.first[1] << "!"`) would be lost when the value is a String (strings are values here, aliasing is not)
                raise "#{f.name}: `<<` on a dynamic value read out of a container (#{i.args[0].op}): a String there would have to be shared with the container; not supported" if (f.count_uses!; i.uses.zero?) || %i[aget hget hval_at].include?(i.args[0].op) && i.args[0].args[0].op != :fld_get && i.args[0].args[0].op != :gget && i.args[0].args[0].op != :param && !(i.args[0].args[0].op == :phi)
                x = i.args[1]
                unless of(f, x) == :dyn then bx = Inst.new(:box, [x, of(f, x)]); bx.ty = :dyn; bx.block = i.block; i.block.insts.insert(i.block.insts.index(i), bx); x = bx end
                i.op = :call; i.args = [fn(:__dyn_push), i.args[0], x]; i.ty = :dyn; changed = true
              end
              if IDX_OPS[i.op] && of(f, i.args[0]) == :dyn && of(f, i.args[1]) # v[k] / v[k] = x on a tagged value: by tag at run time (string, array or hash)
                if i.args.size != (i.op == :idx ? 2 : 3)
                  message = "multi-argument indexing on a dynamic receiver: not supported"
                  string = Inst.new(:sconst, [message]); string.ty = :str; string.block = i.block
                  i.block.insts.insert(i.block.insts.index(i), string)
                  i.op = :call; i.args = [fn(:__raise_type_error), string]; i.ty = nil
                  i.load_refusal = message
                  changed = true
                  next
                end
                kt = of(f, i.args[1])

                if kt != :int && kt != :int? && kt != :dyn # a non-integer key: a hash (a tagged key is decided at run time)
                  c = Inst.new(:call, [fn(:__dyn_hash), i.args[0]]); c.ty = [:hash, :dyn, :dyn]; c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c)
                  i.args[0] = c
                else
                  nm = i.op == :idx ? (kt == :dyn ? :__dyn_idx_dyn : :__dyn_idx) : (kt == :dyn ? :__dyn_idx_set_dyn : :__dyn_idx_set)
                  g = fn(nm)
                  g.ptypes[0] = :dyn; g.ptypes[1] = :dyn if kt == :dyn
                  g.ptypes[2] = :dyn if i.op == :idx_set # the stored value is tagged for the by-tag store
                  i.op = :call; i.args = [g, *i.args]; i.ty = :dyn
                end
                changed = true
              end
              if ARR_READ_WRITE_OPS[i.op] && of(f, i.args[0]) == :dyn # a tagged value used as an array: unbox (trapping on another tag)
                c = Inst.new(:call, [fn(:__dyn_arr), i.args[0]]); c.ty = [:arr, :dyn]; c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c)
                i.args[0] = c; changed = true
              end
              if i.op == :alen && hsh(of(f, i.args[0])) then i.op = :hcap; changed = true end # h.size guessed as an array length (hcap: the entry count)
              if AGET_ALEN_OPS[i.op] && hsh(of(f, i.args[0])) # a hash iterated as an array (the lowering could not tell): its pairs
                h = i.args[0]
                pairs = (@pairs_of ||= {})[h] ||= begin
                  c = Inst.new(:call, [fn(:__hash_to_a), h]); c.ty = [:arr, [:arr, :dyn]]; c.block = h.op == :param ? f.entry : h.block
                  at = h.op == :param || h.op == :phi ? 0 : h.block.insts.index(h) + 1
                  c.block.insts.insert(at, c); c
                end
                i.args[0] = pairs; changed = true
              end
              if HASH_OPS[i.op] && of(f, i.args[0]) == :dyn
                c = Inst.new(:call, [fn(:__dyn_hash), i.args[0]]); c.ty = [:hash, :dyn, :dyn]; c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c)
                i.args[0] = c; changed = true
              end
              if INT_ONLY_OPS[i.op] && i.args.any? { of(f, _1) == :dyn } # integer-only operators: a tagged operand is unboxed (trapping on a non-integer)
                if i.op == :mod then dyn_op(f, i)
                else
                  i.args = i.args.map { |a| of(f, a) == :dyn ? (c = Inst.new(:call, [fn(:__dyn_int), a]); c.ty = :int; c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c); c) : a }
                end
                changed = true
              end
              # integer positions of the raw and container ops: a tagged index is unboxed
              int_slots = INT_SLOTS[i.op]
              int_slots&.each do |k|
                next unless (a = i.args[k]).is_a?(Inst) && of(f, a) == :dyn
                c = Inst.new(:call, [fn(:__dyn_int), a]); c.ty = :int; c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c)
                i.args[k] = c; changed = true
              end
              dyn_print(f, i) if DYN_PRINT_OPS[i.op] && of(f, i.args[0]) == :dyn
              # irreversible: a scalar may still widen to :dyn (a string element becoming tagged), so scalars wait for
              # the settled round; containers and objects go as soon as their type is known
              if @settled && i.op == :call && i.args[0].name.to_s.sub(/\$.*/, "") == "__arr_flatten" &&
                 (at = of(f, i.args[1])) && arr(at) && at[1] && at[1] != :dyn # the elements are known: no tag test, no recursion
                nested = i.args[0].name.to_s.sub(/\$.*/, "") == "__arr_flatten" ? :__arr_flatten_nested_all : :__arr_flatten_nested
                i.args[0] = fn(arr(at[1]) ? nested : :__arr_dup); i.ty = nil; i.bound_to = nil
                f.all.each { |u| u.ty = nil if (u.op == :phi ? u.args.map(&:last) : u.args).include?(i) } # what the old result shaped re-derives
                changed = true
              end
              if i.op == :inspect_v && !provisional?(f, i.args[0])
                operand = i.args[0]
                inspect_v(f, i)
                unless i.op == :inspect_v
                  if arr(of(f, operand)) then i.assumed = [operand, :arr]
                  elsif hsh(of(f, operand)) then i.assumed = [operand, :hash]
                  else assume_type(f, i, operand) end
                end
              end
            end
            if i.op == :to_i && !i.strict && of(f, i.args[0]) == :dyn
              # Discover and type the tagged conversion in the fixpoint, not
              # in strings() after its callee's signature can no longer settle.
              i.op = :call; i.args = [fn(:__dyn_to_i), i.args[0]]; i.ty = :int; changed = true
            end
            index(f, i) if i.op == :idx || i.op == :idx_set
            if standalone && (i.op == :libm || i.op == :pow && i.args.any? { of(f, _1) == :float }) # no libc: the Ruby libm
              name = i.op == :libm ? :"__libm_#{i.args[0]}" : :__libm_pow
              args = i.op == :libm ? i.args[1..] : i.args
              args = args.map { |v| coerce(f, i.block, i, v, :float) }
              i.op = :call; i.args = [fn(name), *args]; changed = true
            end
            t = infer(f, i)
            was = i.ty
            if i.op == :call && generic?(i.args[0]) && i.bound_to && !i.bound_to.equal?(i.args[0])
              i.ty = t; i.bound_to = i.args[0]; changed = true # re-instanced: the new instance's result replaces the old one's (exact, not joined)
            else
              i.bound_to = i.args[0] if i.op == :call && generic?(i.args[0])
              set.(i.ty, t) { i.ty = _1 }
            end
            bufferize(f, i) if i.ty == :strbuf && was != :strbuf # the cell now flows through this value (phi, call result, ...)
            case i.op
            when :source_guard
              receiver = i.args[0]
              type = of(f, receiver)
              next unless @settled && !provisional?(f, receiver)
              assume_type(f, i, receiver)
              if type == :str || arr(type)
                handle = Inst.new(:handle, [receiver]); handle.ty = :int; handle.block = i.block
                i.block.insts.insert(i.block.insts.index(i), handle)
                i.op = :call; i.args = [fn(:__source_value_guard), handle]; i.ty = nil
              elsif SCALAR_SOURCE_TYPES[type] || hsh(type) || classes_of(type)
                i.op = :const; i.args = [0]; i.ty = :nil
              else
                raise "mutation through unsupported source-value representation: #{type.inspect}"
              end
              changed = true
            when :call
              callee = i.args[0]
              # a tagged value's inspect/to_s may belong to a user class behind the tag: once the classes that flow into
              # tagged slots are known (settled), the tag decides -- object arm dispatches, the rest stays builtin
              if @settled && !i.dyn_split && DYN_STRINGIFY_NAMES[callee.name] && (users = boxed_user_classes.select { |k| k.find_method(callee.name == :__dyn_inspect ? :inspect : :to_s) }).any?
                mname = callee.name == :__dyn_inspect ? :inspect : :to_s
                split_dyn_object(f, i, i.args[1], users) { |un, ob| m = Inst.new(:mcall, [mname, un]); m.block = ob; ob.insts << m; m }
                changed = true; next
              end
              # a hash printed before its keys were known (a writer typed after settle): the variant follows the key type
              if HASH_INSPECT_NAMES[base = callee.name.to_s.sub(/\$\d+\z/, "").to_sym] && (ht = of(f, i.args[1])) && hsh(ht) && ht[1]
                want = ht[1] == :sym ? :__hash_inspect_sym : ht[1] == :dyn ? :__hash_inspect_dyn : :__hash_inspect
                if base != want then callee = i.args[0] = fn(want); changed = true end # (an instance of the right family stays)
              end
              if generic?(callee) && clashes?(callee, i.args[1..].map { of(f, _1) }) # a call rewritten into a generic this very visit
                callee = i.args[0] = instance_for(callee, i.args[1..].map { of(f, _1) }, funcs); changed = true
                # the old callee's result shaped this value and (inside a generic) this function's result; both re-derive
                i.ty = nil
                if generic?(f) then f.rtype = nil; funcs.each { |g| g.all.each { |u| u.ty = nil if u.op == :call && u.args[0].equal?(f) } } end
              end
              # a builtin family method bound while the receiver's type was provisional: if the receiver is now
              # another kind (a tagged value, a string where an array was guessed), undo the binding and rebind
              if !ENV["NOREBIND"] && !@settled && callee.name == :__str_set_at && of(f, i.args[1]) == :dyn && !prelude?(f) # s[i] = v bound as a string store while s was provisionally a string
                i.op = :idx_set; i.args = i.args[1..]; i.ty = nil; i.bound_to = nil; changed = true
                forget_params(callee, funcs); next
              end
              if !@settled && i.routed && ROUTED_ORDER_NAMES[i.routed] && callee.name.to_s =~ /\A__arr_(sort|min|max)(\$\d+)?\z/ && (rt = of(f, i.args[1])) && arr(rt) && rt[1] == :sym
                i.args[0] = fn(:"__arr_#{i.routed}_sym"); i.ty = nil; i.bound_to = nil; changed = true; next # symbols order by name, bound while the element type was unknown
              end
              if !@settled && i.routed && (fm = callee.name.to_s[/\A__(str|arr|hash|num)_/, 1]) && (rt = of(f, i.args[1])) && !prelude?(f)
                kind_now = rt == :str ? "str" : arr(rt) ? "arr" : hsh(rt) ? "hash" : NUM_FAMILY_TYPES[rt] ? "num" : nil
                if kind_now != fm && (rt == :dyn || kind_now)
                  mn = i.routed
                  i.op = :mcall; i.args = [mn, *i.args[1..]]; i.ty = nil; i.bound_to = nil; i.routed = nil; bind(f, i); changed = true
                  forget_params(callee, funcs); next
                end
              end
              i.args[1..].each_with_index { |a, k| (make_arr_cell(f, a, i); changed = true) if (pt = callee.ptypes[k]) && cell?(pt) && (arr(pt[1]) && arr(of(f, a)) || hsh(pt[1]) && hsh(of(f, a))) } # the callee grows this container: pass a cell
              unless generic?(callee) && deferred_generic?(callee, i.args[1..].map { of(f, _1) })
                i.args[1..].each_with_index { |a, k| set.(callee.ptypes[k], of(f, a)) { callee.ptypes[k] = _1 } unless k == 0 && callee.cls } # self is the defining class, whatever subclass arrives
              end
            when :pcall
              arms, recv, *args = i.args
              # the receiver's class set may have grown since this dispatch was built: add the new classes' arms
              if (rt = of(f, recv)) && (cs = classes_of(rt)) && (missing = cs - arms.map { |(k, _, _)| k.name }).any?
                mname = arms.find { |(_, kd, pl)| kd == :call }&.then { |(_, _, pl)| pl.name.to_s.split("#").last.delete("'").to_sym }
                mname ||= (i.respond_to?(:mname) && i.mname)
                if mname
                  missing.each { |c| arms << [@classes[c], *resolve(@classes[c], mname, args.size, trap_missing: true)] }
                  changed = true
                end
              end
              # an arm that grows a container argument wants a cell: every call arm takes the cell, and the argument is wrapped once
              args.each_with_index do |a, k|
                pt = arms.map { |_, kd, pl| kd == :call ? pl.ptypes[k + 1] : nil }.find { |t| t && cell?(t) }
                next unless pt && (arr(pt[1]) && arr(of(f, a)) || hsh(pt[1]) && hsh(of(f, a)) || a.op == :cell_get)
                make_arr_cell(f, a, i); changed = true
                arms.each { |_, kd, pl| (pl.ptypes[k + 1] ||= pt[1]; arr_cell_param(pl, pl.params[k + 1])) if kd == :call && !cell?(pl.ptypes[k + 1]) }
              end
              args = i.args[2..]
              args.each_with_index do |a, k| # what the arms store into a cell comes back to the caller's cell
                next unless (at = of(f, a)) && cell?(at)
                arms.each do |_, kd, pl|
                  next unless kd == :call && (pt = pl.ptypes[k + 1]) && cell?(pt) && join(at, pt) != at
                  at = join(at, pt); a.op == :param ? f.ptypes[f.params.index(a)] = at : a.ty = at; changed = true
                end
              end
              arms.each do |klass, kind, payload|
                case kind
                when :call
                  payload.ptypes[0] = klass.name
                  args.each_with_index { |a, k| set.(payload.ptypes[k + 1], of(f, a)) { payload.ptypes[k + 1] = _1 } }
                when :fld_set then set.(@ivars[klass.name][payload], of(f, args[0])) { @ivars[klass.name][payload] = _1 }
                end
              end
            when :sendsw
              arms, _, recv, *args = i.args
              arms.each do |_, kind, payload|
                case kind
                when :call
                  args.each_with_index { |a, k| set.(payload.ptypes[k + 1], of(f, a)) { payload.ptypes[k + 1] = _1 } }
                when :fld_set then k = of(f, recv); set.(@ivars[k][payload], of(f, args[0])) { @ivars[k][payload] = _1 } if k
                end
              end
            when :ret then set.(f.rtype, of(f, i.args[0])) { f.rtype = _1 } unless f.result_unused
            when :cell_set
              c, v = i.args
              if (vt = of(f, v)) && (ct = of(f, c)) && cell?(ct) && join(ct[1], vt) != ct[1]
                nt = [:cell, join(ct[1], vt)]
                (c.op == :param ? f.ptypes[f.params.index(c)] = nt : c.ty = nt); changed = true
                if c.op == :fld_get && (k = of(f, c.args[0])) then @ivars[k][c.args[1]] = join(@ivars[k][c.args[1]], nt) end # the field holds the cell: it widens too
                @consts[c.args[0]] = join(@consts[c.args[0]], nt) if c.op == :gget
              end
            when :cell_new # the allocation inside the cell is what the GC scans: it takes the cell's inner type
              if (ct = i.ty) && cell?(ct) && ct[1].is_a?(Array) && (a = i.args[0]).op != :param && a.op != :const && a.ty != ct[1] && (a.ty.nil? || join(a.ty, ct[1]) == ct[1])
                a.ty = ct[1]; changed = true
              end
            when :aset
              a, _, v = i.args
              nt = [:arr, of(f, v)]
              cur = of(f, a)
              if of(f, v) && (cur.nil? || (arr(cur) && join_storage(f, cur, nt) != cur))
                a = a.args[0] while a.op == :aset # widen the container at its origin, so earlier stores see it too
                if a.op == :call && a.args[0].is_a?(Func) && prelude?(a.args[0]) && !returned_param_index(a.args[0]) && arr(cur) && cur[1] && join(cur, nt)[1] == :dyn && !prelude?(f)
                  # a prelude result ([0.5] * n) given another kind of element: copied with tagged elements first (the callee's own body keeps its shape)
                  cp = Inst.new(:call, [fn(:__box_elems_arr), a]); cp.ty = [:arr, :dyn]; cp.block = a.block; a.block.insts.insert(a.block.insts.index(a) + 1, cp)
                  f.all.each { |u| swap_operand(u, a, cp) unless u.equal?(cp) }
                else
                  a.op == :param ? f.ptypes[f.params.index(a)] = join_storage(f, cur, nt) : a.ty = join_storage(f, cur, nt)
                  if CONTAINER_ELEM_READ_OPS[a.op] && (pt = of(f, a.args[0])) # an array read out of a container (rows[i] << x): the parent's element type widens with it
                    jt = join(cur, nt)
                    npt = arr(pt) ? [:arr, join(pt[1], jt)] : hsh(pt) ? [:hash, pt[1], join(pt[2], jt)] : nil
                    if npt && npt != pt
                      pr = a.args[0]; pr = pr.args[0] while CONTAINER_SET_OPS[pr.op]
                      pr.op == :param ? f.ptypes[f.params.index(pr)] = npt : pr.ty = npt
                    end
                  end
                end
                changed = true
              end
            when :hset
              h, k, v = i.args
              kt, vt = of(f, k), of(f, v)
              if kt && vt && vt != :nil
                nt = [:hash, kt, vt]; cur = of(f, h)
                if cur.nil? || join(cur, nt) != cur
                  h = h.args[0] while h.op == :hset
                  if h.op == :call && h.args[0].is_a?(Func) && !prelude?(h.args[0]) && hsh(cur) && cur[1] && join(cur, nt)[1] != cur[1] && !h.args[0].returns_fresh
                    raise "#{f.name}: a key of another kind stored into a Hash returned by #{h.args[0].name} (an element of its argument): the source would have to change representation; not supported"
                  end
                  h.op == :param ? f.ptypes[f.params.index(h)] = join(cur, nt) : h.ty = join(cur, nt); changed = true
                end
                h = h.args[0] while h.op == :hset
                if %i[hget hval_at aget].include?(h.op) && (pt = of(f, h.args[0])) # a hash read out of a container (root["a"]["b"] = v): the parent's element type widens with it
                  jt = join(cur, nt)
                  npt = arr(pt) ? [:arr, join(pt[1], jt)] : hsh(pt) ? [:hash, pt[1], join(pt[2], jt)] : nil
                  if npt && npt != pt
                    pr = h.args[0]; pr = pr.args[0] while %i[aset hset].include?(pr.op)
                    pr.op == :param ? f.ptypes[f.params.index(pr)] = npt : pr.ty = npt
                    changed = true
                  end
                end
                if h.op == :fld_get && (k = of(f, h.args[0])) && !poly?(k) && @classes[k] && (it = @ivars[k][h.args[1]]) != (jt = join(it, join(cur, nt))) # the field's hash widens too: the read is recomputed from the table each round
                  @ivars[k][h.args[1]] = jt; changed = true
                end
              end
            when :fld_set
              o, ix, v = i.args; k = of(f, o)
              k = k[1][0] if poly?(k) # self as a set {class, descendants}: the field is recorded on the class whose method writes it (ivar_type joins the hierarchy)
              if k && !@classes[k]&.native_words&.value?(ix)
                set.(@ivars[k][ix], of(f, v)) { @ivars[k][ix] = _1 }
              end
              # a cell stored into a field: what the field's other writers put in it comes back to the cell (shared growth)
              if k && (vt = of(f, v)) && cell?(vt) && (it = @ivars[k][ix]) && cell?(it) && join(vt, it) != vt
                nt = join(vt, it); v.op == :param ? f.ptypes[f.params.index(v)] = nt : v.ty = nt; changed = true
              end
            when :gset then set.(@consts[i.args[0]], of(f, i.args[1])) { @consts[i.args[0]] = _1 }
            end
          end
        end
        changed = true if @discovery_epoch != discovery_epoch
        unless changed
          if !@no_defer then @no_defer = true; changed = true; next end # a round with deferrals released (a container typed only through a deferred call)
          if !@settled && !@promoted && promote_geometric(funcs) then @promoted = true; changed = true; next end
          break if @settled # second convergence: prints resolved and types stable
          @settled = true; @settled_epoch = @discovery_epoch; changed = true # commit only against this discovered graph
          zero_checks(funcs)
        end
      end
      @settled = false; @promoted = false; @no_defer = false
      funcs.each do |f|
        f.all.each do |i|
          next unless i.op == :gget && !@consts.key?(i.args[0])
          # a $global or an object's @ivar never assigned reads as nil; a bare constant is an error
          if i.args[0].to_s =~ /[$@]/ then i.op = :const; i.args = [0]; i.ty = :nil
          else raise "uninitialized constant #{i.args[0]}" end # (a read inside a method or branch was made a NameError at run time during the fixpoint)
        end
      end
      # classes that appear in any poly type carry a tag word
      # the layout (class id word, field base) is a property of the whole hierarchy: a
      # superclass's methods write fields through `self` typed as the superclass
      tag_class = ->(c) { related(c).each { _1.tagged = true } }
      tag = ->(t) { classes_of(t)&.each { tag_class.(@classes[_1]) } if poly?(t) || arr(t) && poly?(t[1]) }
      funcs.each { |f| f.all.each { tag.(_1.ty) }; f.ptypes.each { tag.(_1) }; tag.(f.rtype) }
      @ivars.each_value { |h| h.each_value { tag.(_1) } }
      # every irreversible by-type rewrite recorded what it assumed; a type that moved afterwards is a
      # compiler bug surfacing as a refusal, not as a wrong answer
      funcs.each do |f|
        f.all.each do |i|
          if i.op == :class_id && !classes_of(of(f, i.args[0]))
            raise "class-id receiver widened after object dispatch in #{f.name}: #{of(f, i.args[0]).inspect}; refusing an invalid object load"
          end
          next unless (a = i.assumed)
          v, kind = a; t = of(f, v)
          t = t[1] if cell?(t) # the operand became a cell holding the container (reads go through cell_get now)
          cur = i.args[0]; ct = cur.is_a?(Inst) ? of(f, cur) : nil # the receiver as it is now: an unbox may have been inserted since
          ok = case kind when :arr then arr(t) || arr(ct) when :hash then hsh(t) || hsh(ct) when :str then t == :str || ct == :str when Array then kind[0] == :exact && t == kind[1] else true end
          raise "type moved after the by-type rewrite of #{i.op} in #{f.name}: assumed #{kind}, now #{t.inspect} (compiler bug: a rewrite fired on a provisional type)" unless ok
        end
      end
      # a container reaching a parameter typed as a differently-shaped container (two callers pass {str=>str} and
      # {sym=>str}): the callee's loads would read the wrong representation. Scalars are boxed at the call; containers cannot be.
      funcs.each do |f|
        f.all.each do |i|
          next unless i.op == :call && !generic?(i.args[0]) && !i.args[0].name.to_s.start_with?("__") # user methods (the library's helpers box as they declare)
          callee = i.args[0]
          i.args[1..].each_with_index do |v, k|
            at, pt = of(f, v), callee.ptypes[k]
            next unless (arr(at) || hsh(at)) && (arr(pt) || hsh(pt)) && at != pt && !cell?(at) && !cell?(pt)
            next if at[1..2].zip(pt[1..2]).all? { |x, y| same_representation?(x, y) }
            raise "#{f.name}: #{at.inspect} passed to #{callee.name} parameter #{k} which other callers shaped as #{pt.inspect}; a method receiving containers of different element types is not supported (call it with one shape, or box the elements)"
          end
        end
      end
      funcs.each { drop_dead_phis(_1) } # a statement-valued merge nobody reads: boxing its arms would keep dead values alive
      funcs.each { convert(_1) }
      funcs.each { |f| f.all.each { |i| i.op = :hset if i.op == :hset_raw } }
      # a user object boxed into a :dyn carries its class id in word 0 and is listed in the DYN
      # descriptor: decided after convert, which is where the boxes are inserted
      funcs.each do |f|
        f.all.each do |i|
          next unless i.op == :box
          (classes_of(i.args[1]) || []).each { |cn| related(@classes[cn]).each { |k| k.tagged = true; k.boxed = true } } # a class or a poly set of classes, with its hierarchy
        end
      end
      # a dispatch whose arms answer in different representations (a float from one class, a tagged value from another):
      # the arms would need boxing per class; refused rather than read a float as a tagged word
      funcs.each do |f|
        f.all.each do |i|
          next unless i.op == :pcall && i.ty
          i.args[0].each do |arm|
            at = arm_type(f, i, arm)
            next if at.nil? || at == :nil || at == i.ty || same_representation?(at, i.ty) || arm[1] == :trap # a nil-typed arm never produced a value (its method's result was unused)
            raise "#{f.name}: #{arm[0].name}##{arm[1] == :call ? arm[2].name.to_s.split("#").last : "attr"} answers #{at.inspect} where other classes answer #{i.ty.inspect}; a dispatch mixing representations is not supported"
          end
        end
      end
      # v[k] on a tagged value went to the builtin by-tag helpers; a user object with its own [] may be behind the tag
      funcs.each do |f|
        f.all.each do |i|
          next if f.name.to_s.start_with?("__") || f.cls&.name.to_s&.start_with?("__") || %w[MatchData Regexp].include?(f.cls&.name.to_s) # library code indexes what it built
          next unless i.op == :call && %i[__dyn_hash __dyn_idx __dyn_idx_dyn __dyn_idx_set __dyn_idx_set_dyn].include?(i.args[0].name.to_s.sub(/\$\d+$/, "").to_sym)
          setter = i.args[0].name.to_s.include?("idx_set")
          uk = @classes.values.select { |k| k.boxed && !k.closure && k.find_method(setter ? :[]= : :[]) }
          raise "#{f.name}: #{setter ? "[]=" : "[]"} on a value that may be a Hash/Array/String or a #{uk.map(&:name).join("/")} (which defines its own); not supported" unless uk.empty?
        end
      end
      funcs.each { strings(_1) }
      # Final class tests can become constants during strings(). Cut their
      # branches before reachability/refusal checking, using final types only.
      funcs.each do |f|
        conditions = f.blocks.filter_map do |b|
          term = b.term
          term.args[0] if term&.op == :condbr && term.args[0].op == :const && term.args[0].ty == :bool
        end
        conditions.uniq.each { fold_branches_on(f, _1) }
      end
    end

    # generic ops whose operands turned out to be strings
    def self.strings(f)
      f.all.each { |i| (i.op = :sconst; i.args = [""]) if i.op == :inspect_v } # unreached: empty array, no element type
      f.all.each do |i| # is_a?: decided here; a poly receiver needs its tag at run time
        next unless i.op == :isa
        v, cname = i.args; t = of(f, v)
        want = { Integer: :int, Float: :float, String: :str, Array: :arr, Hash: :hash, Symbol: :sym, NilClass: :nil, TrueClass: :bool, FalseClass: :bool }[cname]
        if t == :int? && %i[Integer Numeric Comparable NilClass].include?(cname) # a nullable int: the sentinel is nil, anything else an Integer
          sent = Inst.new(:const, [INT_NIL]); sent.ty = :int; sent.block = i.block; i.block.insts.insert(i.block.insts.index(i), sent)
          i.op = :cmp; i.args = [v, sent]; i.cond = cname == :NilClass ? :eq : :ne; i.ty = :bool; next
        end
        if cname == :Numeric && !t.nil? && t != :dyn && !poly?(t) then i.op = :const; i.args = [%i[int int? float].include?(t) || big?(t) || (t.is_a?(Symbol) && @classes[t] && ancestor?(@classes[t], :Numeric)) ? 1 : 0]; i.ty = :bool; next end
        if cname == :Comparable && !t.nil? && t != :dyn && !poly?(t) then i.op = :const; i.args = [%i[int int? float str].include?(t) || (t.is_a?(Symbol) && @classes[t] && ancestor?(@classes[t], :Comparable)) ? 1 : 0]; i.ty = :bool; next end
        if %i[Object BasicObject Kernel].include?(cname) && !t.nil? then i.op = :const; i.args = [1]; i.ty = :bool; next end # everything is one
        if cname == :Enumerable && t && (arr(t) || hsh(t)) then i.op = :const; i.args = [1]; i.ty = :bool; next end
        if t == :dyn
          i.op = :isa_dyn; i.args = [v, cname] # tag test, or class id for user classes
        elsif poly?(t) && (@classes[cname] || @lower.modules.include?(cname))
          # which members of the set descend from cname? none -> false; all -> true; some -> compare ids
          hits = t[1].select { |c| ancestor?(@classes[c], cname) }
          if hits.empty? then i.op = :const; i.args = [0]; i.ty = :bool
          elsif hits.size == t[1].size then i.op = :const; i.args = [1]; i.ty = :bool
          elsif hits.size == 1 then i.op = :isa_tag; i.args = [v, @classes[hits[0]].id] # compare the class id in word 0
          else i.op = :isa_tags; i.args = [v, hits.map { @classes[_1].id }] end
        else
          yes = want ? (want == :arr || want == :hash ? (t.is_a?(Array) && t[0] == want) : t == want || (want == :int && t == :int?)) : (t == cname || (t.is_a?(Symbol) && @classes[t] && ancestor?(@classes[t], cname)))
          i.op = :const; i.args = [yes ? 1 : 0]; i.ty = :bool
        end
      end
      f.blocks.each do |b| # truthiness of a nullable int: not the sentinel
        t = b.term
        next unless t&.op == :condbr && of(f, t.args[0]) == :int?
        sent = Inst.new(:const, [INT_NIL]); sent.ty = :int; sent.block = b
        c = Inst.new(:cmp, [t.args[0], sent], :ne); c.ty = :bool; c.block = b
        b.insts.insert(b.insts.index(t), sent, c); t.args[0] = c
      end
      f.all.each do |i|
        case i.op
        when :add, :sub, :mul, :div, :mod
          i.op = :scat if i.op == :add && of(f, i.args[0]) == :str
        when :cmp
          l, r = i.args
          if of(f, l) == :str && of(f, r) == :str # nil stays a pointer compare
            case i.cond
            when :eq then i.op = :seq; i.cond = nil
            when :ne then i.op = :sne; i.cond = nil
            else i.op = :scmp # ordering: rt_str_cmp then compare the sign with cond
            end
          end
          if of(f, l) == :int? && of(f, r) == :nil then r.args[0] = INT_NIL; r.ty = :int
          elsif of(f, r) == :int? && of(f, l) == :nil then l.args[0] = INT_NIL; l.ty = :int
          elsif %i[eq ne].include?(i.cond) && [of(f, l), of(f, r)].map(&:to_s).sort == %w[bool nil] && [l, r].any? { |v| v.op == :const && v.ty == :nil }
            # nil == false: both are the word 0, but they are different objects. A literal nil against a bool is never equal.
            i.op = :const; i.args = [i.cond == :eq ? 0 : 1]; i.ty = :bool; i.cond = nil
          end
        when :to_s # (by type, resolved in the fixpoint's settled round; anything left is an int)
          t = of(f, i.args[0])
          if t == :int? && !f.name.to_s.start_with?("__opt_") then i.op = :call; i.args = [fn(:__opt_to_s), i.args[0]]
          elsif t == :int? then i.op = :itos # inside __opt_to_s / __opt_inspect: the nil case was tested already
          elsif t == :nil then i.op = :sconst; i.args = [""] # nil.to_s: "" (after the fixpoint a nil is final)
          elsif t == :bool then i.op = :bool_to_s
          elsif t == :float then i.op = :call; i.args = [fn(:__float_to_s), i.args[0]]
          elsif (cs = classes_of(t)) # an object in a string: its to_s, or #<Klass>
            if cs.any? { @classes[_1].find_method(:to_s) } then i.op = :mcall; i.args = [:to_s, i.args[0]]; bind(f, i); i.ty = :str; changed = true
            else i.op = :sconst; i.args = ["#<#{cs.first}>"] end
          elsif t == :str then i.op = :str_or_empty
          elsif t == :dyn then i.op = :call; i.args = [fn(:__dyn_to_s), i.args[0]]; i.ty = :str; changed = true # (dyn is final: nothing widens past it)
          elsif !@settled && t == :sym && %i[aget hget hval_at idx phi param fld_get call apop].include?(i.args[0].op) then nil # a Symbol element may still widen to dyn: wait
          elsif t == :sym then i.op = :call; i.args = [fn(:__sym_name), i.args[0]]; i.ty = :str; changed = true
          elsif t == :dyn then i.op = :call; i.args = [fn(:__dyn_to_s), i.args[0]]; i.ty = :str; changed = true
          elsif arr(t) || hsh(t) # a container's to_s is its inspect: through the tagged printer (boxing first)
            bx = Inst.new(:box, [i.args[0], t]); bx.ty = :dyn; bx.block = i.block; i.block.insts.insert(i.block.insts.index(i), bx)
            i.op = :call; i.args = [fn(:__dyn_to_s), bx]; i.ty = :str; changed = true
          else i.op = :itos end
        when :to_i
          if of(f, i.args[0]) == :str then i.op = :stoi
          elsif of(f, i.args[0]) == :dyn then i.op = :call; i.args = [fn(:__dyn_to_i), i.args[0]]; i.ty = :int
          elsif of(f, i.args[0]) == :nil && i.args[0].op == :const then i.op = :const; i.args = [0]; i.ty = :int end # nil.to_i
        when :to_f
          if of(f, i.args[0]) == :float then i.op = :nop; i.ty = :float # already a Float
          elsif of(f, i.args[0]) == :dyn then i.op = :call; i.args = [fn(:__dyn_to_f), i.args[0]]; i.ty = :float
          elsif of(f, i.args[0]) == :str then i.op = :call; i.args = [fn(:__str_to_f), i.args[0]]; i.ty = :float end
        when :alen
          if of(f, i.args[0]) == :int then i.op = :const; i.args = [8]; i.ty = :int # Integer#size: 8 bytes (the lowering guessed an array)
          elsif of(f, i.args[0]) == :sym then nm = Inst.new(:call, [fn(:__sym_name), i.args[0]]); nm.ty = :str; nm.block = i.block; i.block.insts.insert(i.block.insts.index(i), nm); i.args = [nm] end

        when :puts_v, :p_v, :print_v
          t = of(f, i.args[0])
          i.op = case i.op
                 when :puts_v then { str: :puts_str, bool: :puts_bool, int?: :puts_opt, nil: :puts_nil }.fetch(t, :puts_i)
                 when :p_v then { str: :p_str, bool: :puts_bool, int?: :p_opt, nil: :puts_nil_word }.fetch(t, :puts_i)
                 else { str: :print_str }.fetch(t, :print_i)
                 end
        when :lshift_or_append
          t = of(f, i.args[0])
          if t == :int then i.op = :shl
          elsif big?(t) then i.op = :shl # a Bignum shift, not an append
          elsif t
            if i.args[0].op == :param || (i.args[0].op == :phi && i.args[0].args.any? { |(_, v)| v.op == :param })
              # the callee's home is rebound, the caller's is not: once the buffer grows they diverge.
              # Needs stable handles for aliased-and-appended values (notes/31). Refuse rather than diverge.
              raise "#{f.name}: `<<` on parameter #{i.args[0]} would not be seen by the caller after growth; not supported yet"
            end
            i.op = :sappend
          end
        end
      end
    end

    # puts/p/print of a Float: format with the prelude's __float_to_s (a call,
    # typed by this same fixpoint), then print the string
    def self.float_print(f, i)
      assume_type(f, i, i.args[0])
      fts = fn(:__float_to_s)
      c = Inst.new(:call, [fts, i.args[0]]); c.block = i.block
      i.block.insts.insert(i.block.insts.index(i), c)
      i.args = [c]
      i.op = :print_v if i.op == :print_v
      i.op = :puts_v if i.op == :p_v # p of a float is unquoted
    end

    FRESH_ORIGINS = %i[sconst scat itos ssub sdup call param phi aget hget fld_get gget].freeze
    # a value whose home cannot be rebound by the appending code: a parameter, or a value loaded
    # from a slot (ivar, element, global) -- possibly loop-carried (phi) or through appends
    def self.alias_origin(v, seen = {})
      return nil if seen[v]; seen[v] = true
      case v.op
      when :param, :fld_get, :aget, :hget, :hval_at, :gget then v
      when :phi then v.args.each { |(_, a)| (r = alias_origin(a, seen)) and return r }; nil
      when :lshift_or_append, :sappend, :bufappend then alias_origin(v.args[0], seen)
      when :unbox then (o = alias_origin(v.args[0], seen)) && %i[aget hget hval_at].include?(o.op) ? o : nil # a narrowed element (v.is_a?(String)) is still the container's
      end
    end

    # A method whose result no caller reads (`parse(text)` as a statement) has a return
    # value in Ruby -- its last expression -- but nothing observes it, so its type must not
    # flow anywhere: a trailing `if` without else would otherwise join (array, nil) into :dyn
    # and widen the array at its origin. Direct calls only; a method reachable through a
    # dispatch (pcall/sendsw/dsend/seam) is assumed read.
    # an integer division by a divisor not known to be nonzero raises ZeroDivisionError:
    # a zcheck before it (cbnz + a call to the raiser; nothing on the happy path but the branch)
    def self.zero_checks(funcs)
      funcs.each do |f|
        f.blocks.each do |b|
          b.insts.dup.each do |i|
            next unless %i[div mod].include?(i.op) && of(f, i) == :int && !i.float?
            d = i.args[1]
            next if d.op == :const && d.args[0] != 0
            next if d.op == :zcheck
            z = Inst.new(:zcheck, [fn(:__raise_zero_div), d]); z.ty = :int; z.block = b
            b.insts.insert(b.insts.index(i), z)
          end
        end
      end
    end

    def self.mark_unused_results(funcs)
      read = {}; read_name = {}
      funcs.each do |f|
        f.all.each do |i|
          case i.op
          when :pcall, :sendsw then i.args[0].each { |(_, kind, payload)| read[payload] = true if kind == :call }
          when :dsend, :adrlbl then i.args.each { read[_1] = true if _1.is_a?(Func) }
          when :to_s, :puts_v, :p_v, :print_v, :inspect_v then read_name[:to_s] = read_name[:inspect] = true # printing an object calls its to_s / inspect once the types say so
          when :alen then read_name[:length] = read_name[:size] = true # a length guessed builtin may turn out to be an object's method
          when :apop then read_name[:pop] = true
          when :add, :sub, :mul, :div, :mod, :lshift_or_append then %i[+ - * / % << coerce].each { read_name[_1] = true } # operators an object may define (and coerce, for `5 + obj`)
          when :scat, :sappend then read_name[:to_str] = true # "s" + obj reads obj.to_str
          end
          (i.op == :phi ? i.args.map(&:last) : i.args).each do |a|
            next unless a.is_a?(Inst)
            read[a.args[0]] = true if a.op == :call
            read_name[a.args[0]] = true if a.op == :mcall # target not bound yet: every method of that name
          end
        end
      end
      funcs.each do |f|
        base = f.name.to_s.split("#").last.sub(/@v\d+\z/, "").to_sym
        unused = !read[f] && !read_name[base] && f.name != :main && !f.patchable && !f.primary && !prelude?(f) # a version is reached through its primary's slot
        f.result_unused = unused
        # Do not erase returns here: binding later-discovered callers can make
        # a previously ignored result live. The next round can update this flag,
        # but cannot reconstruct an erased return operand.
      end
    end

    # prelude generics: top-level functions named __arr_* / __merge_*; one instance per
    # distinct container type they are called with
    # Container copiers retain their source element type, just like array/hash
    # helpers. Joining different callers into a dyn input would make their own
    # arguments require recursive copies instead of copying the elements once.
    def self.generic?(f) = f.name.to_s.start_with?("__arr_", "__merge_", "__hash_", "__fd_lines_of", "__num_", "__box_elems_") && !f.cls && !@lower.user_family_defs&.include?(f.name) # a user's reopened-builtin body is one function, typed by join
    def self.clashes?(f, ts)
      # containers: one instance per exact element type (a narrower array passed where a wider one
      # was seen would need its elements re-represented, not just a wider parameter)
      f.ptypes.zip(ts).any? { |cur, t| cur && t && cur != t && ((arr(cur) || arr(t) || hsh(cur) || hsh(t)) && !(arr(cur) && arr(t) && cur[1].nil?) && !(arr(cur) && arr(t) && t[1].nil?) || join(cur, t) == :dyn || int_float?(cur, t)) }
    end
    # an Integer and a Float caller of the same prelude function get separate instances: joining
    # to Float would turn 10.clamp(1, 5) into 5.0
    def self.int_float?(a, b) = (%i[int int?].include?(a) && b == :float) || (a == :float && %i[int int?].include?(b))

    # a generic already shaped by another caller, called with a container whose elements are
    # not known yet: neither join nor instance -- wait for the elements
    # a condbr on a constant becomes a br; the arm that can no longer run is dropped from the
    # function (with the phi edges from it), so nothing in it is typed any more
    def self.fold_branches_on(f, c)
      f.blocks.each do |b|
        t = b.term
        next unless t && t.op == :condbr && t.args[0].equal?(c)
        taken, dropped = c.args[0] == 1 ? [t.args[1], t.args[2]] : [t.args[2], t.args[1]]
        t.op = :br; t.args = [taken]
        dropped.phis.each { |p| p.args.reject! { |(pred, _)| pred == b } }
      end
      # unreachable blocks go, and their phi edges with them
      seen = {}; work = [f.entry]
      until work.empty?
        b = work.shift; next if seen[b]
        seen[b] = true; work.concat(b.succs)
      end
      f.blocks.select! { seen[_1] }
      f.blocks.each { |b| b.phis.each { |p| p.args.select! { |(pred, _)| seen[pred] } } }
    end

    # a caller left this prelude function: its parameter types came partly from that caller and
    # re-derive from the ones that remain (every live call re-joins its arguments each round).
    # Only functions no user code can see directly (prelude), and not their class methods.
    def self.forget_params(callee, funcs, seen = {})
      return if callee.cls || !callee.name.to_s.start_with?("__") || seen[callee]
      seen[callee] = true
      callee.ptypes = Array.new(callee.params.size)
      callee.rtype = nil
      funcs.each { |g| g.all.each { |u| u.ty = nil if u.op == :call && u.args[0].equal?(callee) } }
      callee.all.each { |u| forget_params(u.args[0], funcs, seen) if u.op == :call && u.args[0].is_a?(Func) } # what it calls was typed from its parameters
    end

    # a value read out of a container whose element type may still move (an element of a mixed literal, a
    # loop-carried element): by-type rewrites on it wait for the settled round
    def self.elem_read?(f, v)
      return false unless v.is_a?(Inst)
      v = v.args[0] while v.op == :nop && v.args[0].is_a?(Inst)
      %i[aget hget hval_at apop].include?(v.op) || (v.op == :phi && v.args.any? { |(_, a)| a.is_a?(Inst) && %i[aget hget hval_at apop].include?(a.op) })
    end

    # an array literal whose every stored value is a literal nil
    def self.all_nil_literal?(v)
      loop do
        case v.op
        when :aset then return false unless v.args[2].op == :const && v.args[2].ty == :nil; v = v.args[0]
        when :anew then return true
        else return false
        end
        return false unless v.is_a?(Inst)
      end
    end

    # a container literal (anew/hnew + stores) whose stored values are of more than one kind
    def self.mixed_literal?(v)
      kinds = []
      loop do
        case v.op
        when :aset then kinds << (v.args[2].ty || v.args[2].op); v = v.args[0]
        when :hset then kinds << (v.args[2].ty || v.args[2].op); v = v.args[0]
        when :anew, :hnew then break
        else return false
        end
        return false unless v.is_a?(Inst)
      end
      kinds.map { |k| k.is_a?(Array) ? k[0] : k }.uniq.size > 1
    end

    def self.literal_origin?(v, seen = {})
      loop do
        return false if seen[v]; seen[v] = true
        if %i[aset hset].include?(v.op) && v.args[0].is_a?(Inst) then v = v.args[0]
        elsif v.op == :phi then return v.args.any? { |(_, a)| a.is_a?(Inst) && literal_origin?(a, seen) } # a loop-carried handle: its entry value
        elsif v.op == :cell_get then v = v.args[0]
        elsif v.op == :cell_new then v = v.args[0]
        else return %i[anew hnew].include?(v.op) end
      end
    end

    # a container type with an element still unknown
    def self.partial?(t) = t.is_a?(Array) && (t[0] == :arr && (t[1].nil? || partial?(t[1])) || t[0] == :hash && (t[1].nil? || t[2].nil?) || t[0] == :cell && partial?(t[1]))

    def self.deferred_generic?(f, ts)
      return false if @no_defer # nothing else can move: let the call shape itself from what is known
      f.ptypes.zip(ts).any? { |cur, t| cur && t && cur != t && (arr(t) && t[1].nil? && arr(cur) || hsh(t) && t[1].nil? && hsh(cur)) }
    end

    def self.instance_for(f, ts, funcs)
      base = f.name.to_s.sub(/\$\d+$/, "")
      @instances ||= {}
      # a call that keeps asking for a new instance of the same generic is a type that never settles
      # (a hash where the helper wants an array): refuse rather than loop
      @instancings ||= Hash.new(0)
      raise "#{base}: instancing does not converge for argument types #{ts.inspect}" if (@instancings[[base, f.object_id]] += 1) > 200
      key = [base, ts.map { arr(_1) || hsh(_1) ? _1 : :_ }]
      @instances[key] ||= begin
        g = @lower.instantiate(f)
        g.ptypes = Array.new(g.params.size); g.rtype = nil
        Passes.trivial_phis(g); funcs << g; g
      end
    end

    # every (value, slot type) pair where i stores a value into a typed slot:
    # container elements, ivars, globals, call parameters, the return slot, phis
    def self.each_flow(f, i)
      case i.op
      when :aset
        t = of(f, i.args[0]); yield i.args[2], t[1] if arr(t)
      when :hset
        t = of(f, i.args[0]); (yield i.args[1], t[1]; yield i.args[2], t[2]) if hsh(t)
      when :fld_set then (k = of(f, i.args[0])) && (yield i.args[2], ivar_type(k, i.args[1]))
      when :fld_set_i then yield i.args[2], :dyn
      when :cell_set then (t = of(f, i.args[0])) && cell?(t) && (yield i.args[1], t[1])
      when :gset then yield i.args[1], @consts[i.args[0]]
      when :call # a generic prelude function takes an instance per container type: no widening of the argument towards another caller's shape
        gen = generic?(i.args[0])
        i.args[1..].each_with_index { |v, k| d = i.args[0].ptypes[k]; yield v, (gen && d.is_a?(Array) && (t = of(f, v)).is_a?(Array) && t != d ? nil : d) }
      when :ret then yield i.args[0], f.rtype unless f.result_unused
      when :phi then i.args.each { |(_, v)| yield v, i.ty } unless f.result_unused && phi_only_returned?(f, i)
      end
    end

    # a container flowing into a :dyn slot must hold :dyn elements itself, or whoever
    # unboxes it later finds raw words. Widened at the container's origin. True if changed.
    def self.widen_elements_to_dyn(f, v, dest = :dyn)
      t = of(f, v)
      return false if big?(t) || (v.op == :call && v.args[0].is_a?(Func) && v.args[0].name.to_s.start_with?("__big_")) # a Bignum boxes as its own leaf (tag 14, 16 bytes): the limbs stay integers
      nt = if dest == :dyn then arr(t) ? [:arr, :dyn] : hsh(t) ? [:hash, :dyn, :dyn] : nil
           else (arr(t) && arr(dest) || hsh(t) && hsh(dest)) ? join(t, dest) : nil end # the slot's own shape
      return false if nt.nil? || t == nt
      v = v.args[0] while %i[aset hset].include?(v.op)
      case v.op
      when :param then f.ptypes[f.params.index(v)] = nt
      when :call
        callee = v.args[0]
        return false unless @settled && !provisional?(f, v)
        return false if partial?(t)
        if nt == [:arr, :dyn] && arr(t) && !heap_container?(t[1]) && !classes_of(t[1]) && fresh_array_result?(callee)
          # This allocation belongs to this caller. Changing the shared
          # helper's return representation would contaminate every other call.
          copy = Inst.new(:call, [fn(:__box_elems_arr), v]); copy.ty = nt; copy.block = v.block
          assume_type(f, copy, v)
          v.block.insts.insert(v.block.insts.index(v) + 1, copy)
          f.replace_uses(v, copy); copy.args = [copy.args[0], v]
          return true
        end
        if generic?(callee) && (rp = returned_param_index(callee)) && v.args[rp + 1] # a generic that returns one of its arguments (to_a, itself, tap): widen that argument instead -- retyping the instance's return would fight its instancing
          return widen_elements_to_dyn(f, v.args[rp + 1], dest)
        end
        callee.rtype = nt # the callee's returned container: its stores box, through its own ret flow
      when :hval_at, :hkey_at, :fld_get, :gget
        return false # a value read out of a hash's own storage / a field / a global: relabelling it would promise tagged
      when :aget, :hget, :apop
        return false unless prelude?(f) # user code: the converting copy at the use (the prelude's flatten/pairs builders keep the relabel they were written against)
        v.ty = nt
                     # elements the container does not hold. The flow inserts a converting copy instead.
      else v.ty = nt
      end
      true
    end

    # A conservative allocation/escape proof, not a helper-name whitelist.
    # No container arguments, observable storage, pointer escape or callbacks;
    # every returned array must descend from a local allocation or another
    # equally closed producer. Cyclic phis need a real allocation seed.
    def self.fresh_array_result?(f, functions = {})
      return false if functions[f] || !prelude?(f) || f.cls || f.ptypes.any? { !_1 || heap_container?(_1) || classes_of(_1) }
      forbidden = %i[gget gset fld_get fld_set native_call sys seam lambda adrlbl handle rawst rawst8 pcall dsend sendsw]
      return false if f.all.any? { |i| forbidden.include?(i.op) ||
        %i[call mcall].include?(i.op) && i.args.any? { |v| v.is_a?(Inst) && heap_container?(of(f, v)) } }
      functions = functions.merge(f => true)
      returns = f.all.select { _1.op == :ret }
      return false if returns.empty?
      pending = returns.map { _1.args[0] }
      visited = {}
      users = Hash.new { |h, v| h[v] = [] }
      grounded = {}
      seeds = []
      until pending.empty?
        v = pending.pop
        return false unless v.is_a?(Inst)
        next if visited[v]
        visited[v] = true
        inputs = case v.op
                 when :anew
                   grounded[v] = true; seeds << v; []
                 when :aset, :nop then [v.args[0]]
                 when :phi then v.args.map(&:last)
                 when :call
                   return false unless fresh_array_result?(v.args[0], functions)
                   grounded[v] = true; seeds << v; []
                 else return false
                 end
        inputs.each { |input| users[input] << v; pending << input }
      end
      # Propagate only genuine allocation evidence, never a cycle's existence.
      cursor = 0
      while cursor < seeds.size
        v = seeds[cursor]; cursor += 1
        users[v].each do |user|
          next if grounded[user]
          grounded[user] = true; seeds << user
        end
      end
      visited.keys.all? { grounded[_1] }
    end

    def self.heap_container?(type) = arr(type) || hsh(type) || cell?(type)

    # the index of the parameter a function returns unchanged (every ret is that param), else nil
    def self.returned_param_index(g)
      rets = g.all.select { _1.op == :ret }.map { _1.args[0] }
      return nil if rets.empty? || rets.any? { !_1.is_a?(Inst) || _1.op != :param }
      ix = g.params.index(rets[0])
      rets.all? { g.params.index(_1) == ix } ? ix : nil
    end

    # replace v by w in one instruction's operands (phi operands are [pred, value] pairs)
    def self.swap_operand(i, v, w)
      i.op == :phi ? i.args.map! { |(bb, x)| [bb, x == v ? w : x] } : i.args.map! { |a| a == v ? w : a }
    end

    # wrap the string v in a cell at its origin; every use of the origin now sees the cell.
    # `use` is the instruction that wanted the cell. Returns the cell.
    def self.make_cell(f, v, use)
      if v.op == :bufderef # already a cell: hand the cell itself to this use
        swap_operand(use, v, v.args[0])
        return v.args[0]
      end
      o = v; o = o.args[0] while %i[sappend scat lshift_or_append].include?(o.op) && o.args[0].ty == :str && !FRESH_ORIGINS.include?(o.op)
      return o if o.ty == :strbuf
      if o.op == :param then f.ptypes[f.params.index(o)] = :strbuf; bufferize(f, o); return o end
      # a load: the slot it came from becomes the cell (every store into it is wrapped by cellflow)
      case o.op
      when :fld_get
        k = of(f, o.args[0]); @ivars[k][o.args[1]] = :strbuf if k
        o.ty = :strbuf; bufferize(f, o); return o
      when :aget, :hget, :apop, :hval_at
        a = o.args[0]; a = a.args[0] while %i[aset hset].include?(a.op)
        root = a; root = root.args[0] while %i[aset hset aget hget hval_at apop unbox].include?(root.op)
        if %i[call pcall sendsw dsend].include?(root.op) # a container a library call built (values, to_a, map ...): its elements are not cells; the String is shared with the source
          raise "#{f.name}: `<<` on an element of a container returned by #{root.op == :call ? root.args[0].name.to_s.sub(/\$\d+$/, "") : "a call"}: the String is shared with the source container (aliasing); not supported"
        end
        t = of(f, a); nt = arr(t) ? [:arr, :strbuf] : [:hash, t[1], :strbuf]
        case a.op # the container's home learns the element type too, else another load of it keeps the old one
        when :param then f.ptypes[f.params.index(a)] = nt
        when :fld_get
          k = of(f, a.args[0]); k = k[1][0] if poly?(k)
          @ivars[k][a.args[1]] = nt if k && @ivars[k]
          a.ty = nt
        when :gget then @consts[a.args[0]] = nt; a.ty = nt
        else a.ty = nt end
        o.ty = :strbuf; bufferize(f, o); return o
      when :gget
        @consts[o.args[0]] = :strbuf; o.ty = :strbuf; bufferize(f, o); return o
      end
      mk = Inst.new(:mkbuf, [o]); mk.ty = :strbuf; mk.block = o.block
      at = o.op == :phi ? 0 : o.block.insts.index(o) + 1
      o.block.insts.insert(at, mk)
      f.replace_uses(o, mk); mk.args = [o]
      bufferize(f, mk); mk
    end

    # ---- arrays grown through parameters: a cell holding the handle (the array analogue of :strbuf)

    # the parameter p of f (an array) becomes [:cell, arr]: every use loads through the cell,
    # every aset that may grow writes the new handle back
    # the parameter an array handle descends from through aset chains and loop phis, if any
    def self.param_origin(f, v, seen = {})
      return nil if seen[v]; seen[v] = true
      case v.op
      when :param then v
      when :aset, :hset then param_origin(f, v.args[0], seen)
      when :phi then v.args.map { |(_, a)| param_origin(f, a, seen) }.compact.first
      end
    end

    def self.arr_cell_param(f, p)
      k = f.params.index(p)
      at = f.ptypes[k]
      f.ptypes[k] = [:cell, at]
      cellify_uses(f, p)
    end

    # wrap the array v in a cell at its origin (the allocation, a load, a parameter), so the
    # callee's growth is visible here: later uses load through the cell, later stores write back
    def self.make_arr_cell(f, v, use)
      if v.op == :cell_get # already a cell: hand the cell itself to this use
        swap_operand(use, v, v.args[0]); return v.args[0]
      end
      o = v
      loop do # the handle chain back to the allocation: through stores, and through loop phis to their entry value
        if %i[aset hset].include?(o.op) && o.args[0].ty.is_a?(Array) then o = o.args[0]
        elsif o.op == :phi && (entry = o.args.find { |(bb, a)| f.blocks.index(bb) < f.blocks.index(o.block) }) then o = entry[1]
        else break end
      end
      if o.op == :param then arr_cell_param(f, o); return o end
      if o.op == :cell_get then swap_operand(use, v, o.args[0]); return o.args[0] end # the chain already lives in a cell: pass that cell
      c = Inst.new(:cell_new, [o]); c.ty = [:cell, of(f, o)]; c.block = o.block
      at = o.op == :phi ? 0 : o.block.insts.index(o) + 1
      o.block.insts.insert(at, c)
      f.replace_uses(o, c); c.args = [o]
      cellify_uses(f, c)
      c
    end

    # c holds a cell with an array; its uses (other than cell consumers) get a load, and an
    # aset on the loaded handle writes the (possibly new) handle back into the cell. Phis and
    # calls into cell parameters pass the cell itself.
    def self.cellify_uses(f, c)
      f.all.dup.each do |u|
        next unless u.args.any? { |a| a == c || (a.is_a?(Array) && a[1] == c) }
        case u.op
        when :cell_get, :cell_set, :cell_new then next
        when :phi # a loop-carried handle becomes the cell on every edge (growth lives in the cell now): the phi is trivial
          u.args = u.args.map { |(bb, _)| [bb, c] }; u.ty = of(f, c)
          f.replace_uses(u, c); next
        when :call then next if (pt = u.args[0].ptypes[u.args.index(c) - 1]) && cell?(pt)
        when :pcall then next if u.args[0].any? { |_, kd, pl| kd == :call && (pt = pl.ptypes[u.args.index(c) - 1]) && cell?(pt) }
        end
        # every use loads afresh right before it: a call or a store in between may have replaced the handle
        g = Inst.new(:cell_get, [c]); g.ty = of(f, c)[1]; g.block = u.block
        u.block.insts.insert(u.block.insts.index(u), g)
        swap_operand(u, c, g)
        if u.op == :lshift_or_append && u.args[0] == g
          len = Inst.new(:alen, [g]); len.ty = :int; len.block = u.block
          u.block.insts.insert(u.block.insts.index(u), len)
          u.op = :aset; u.args = [g, len, u.args[1]]
        end
        if (u.op == :aset || u.op == :hset) && u.args[0] == g # a store may grow: the new handle goes back into the cell, and later code reads the cell
          st = Inst.new(:cell_set, [c, u]); st.ty = :int; st.block = u.block
          u.block.insts.insert(u.block.insts.index(u) + 1, st)
          f.replace_uses(u, c); st.args = [c, u]
          cellify_uses(f, c) # the uses just redirected to c need their own loads
          return
        end
      end
    end

    STRBUF_CONSUMERS = %i[bufappend mkbuf bufderef].freeze
    # v now holds a :strbuf. Every use that wants the string gets a load through the cell;
    # appends go through the cell; calls into :strbuf parameters, returns of a :strbuf
    # function and phis pass the cell itself (phis become :strbuf and are fixed in turn).
    def self.bufferize(f, v, seen = {})
      return if seen[v]; seen[v] = true
      f.all.each do |u|
        next unless u.args.any? { |a| a == v || (a.is_a?(Array) && a[1] == v) }
        case u.op
        when *STRBUF_CONSUMERS then next
        when :lshift_or_append then u.op = :bufappend; u.ty = :strbuf; bufferize(f, u, seen); next
        when :phi then u.ty = :strbuf; bufferize(f, u, seen); next
        when :call then next if u.args[0].ptypes[u.args.index(v) - 1] == :strbuf
        when :ret then (f.rtype = :strbuf; next) if f.rtype.nil? || f.rtype == :str || f.rtype == :strbuf
        when :aset, :fld_set then next if u.args[2] == v # stored as the cell: the slot type widens to :strbuf
        when :hset then next if u.args[2] == v && u.args[1] != v
        when :gset then next
        end
        d = Inst.new(:bufderef, [v]); d.ty = :str; d.block = u.block
        u.block.insts.insert(u.block.insts.index(u), d)
        swap_operand(u, v, d)
      end
    end

    # an operator with a Bignum operand: the other operand is lifted (coerce, int -> big) and
    # the op becomes a prelude call. Compares go through __big_cmp and test its sign.
    BIG_OPS = { add: :__big_add, sub: :__big_sub, mul: :__big_mul, div: :__big_div, mod: :__big_mod, and: :__big_and, or: :__big_or, xor: :__big_xor }.freeze
    def self.big_op(f, i)
      if (ft = i.args.find { of(f, _1) == :float }) && !%i[shl shr pow and or xor].include?(i.op) # bignum + 1.5: both sides as floats
        i.args = i.args.map { |v| big?(of(f, v)) ? Inst.new(:call, [fn(:__big_to_f), v]).tap { _1.ty = :float; _1.block = i.block; i.block.insts.insert(i.block.insts.index(i), _1) } : v }
        i.ty = :float unless i.op == :cmp
        return
      end
      if %i[shl shr pow].include?(i.op) # the right operand stays a machine integer (a shift count / an exponent)
        l = big?(of(f, i.args[0])) ? i.args[0] : coerce(f, i.block, i, i.args[0], BIG)
        r = i.args[1]
        r = Inst.new(:call, [fn(:__big_to_int), r]).tap { _1.ty = :int; _1.block = i.block; i.block.insts.insert(i.block.insts.index(i), _1) } if big?(of(f, r))
        callee = fn({ shl: :__big_shl, shr: :__big_shr, pow: :__big_pow }.fetch(i.op))
        i.op = :call; i.args = [callee, l, r]; i.ty = BIG
        return
      end
      l, r = i.args.map { |v| big?(of(f, v)) ? v : coerce(f, i.block, i, v, BIG) } # lift the int operand now, so the callee is typed BIG from the start
      if i.op == :cmp
        c = Inst.new(:call, [fn(:__big_cmp), l, r]); c.ty = :int; c.block = i.block
        i.block.insts.insert(i.block.insts.index(i), c)
        z = Inst.new(:const, [0]); z.ty = :int; z.block = i.block; i.block.insts.insert(i.block.insts.index(i), z)
        i.args = [c, z] # cond unchanged: (a < b) is (cmp(a, b) < 0)
      else
        fn = fn(BIG_OPS.fetch(i.op))
        i.op = :call; i.args = [fn, l, r]; i.ty = BIG
      end
    end

    # Loop-carried integers that grow geometrically cannot be 64-bit honestly: a phi whose
    # back-edge value adds two things that both depend on it (fib), or multiplies something
    # that depends on it by anything but a constant 0/1 (q = q * k), becomes a Bignum. Counters
    # (i + 1) and sums of independent data (sum + a[i]) stay ints and keep their overflow trap.
    def self.promote_geometric(funcs)
      promoted = false
      funcs.each do |f|
        next if prelude?(f) # the preludes are written to fit
        f.blocks.each do |h|
          next unless h.name.to_s.start_with?("head")
          phis = h.phis.select { _1.ty == :int }
          next if phis.empty?
          back = ->(p) { p.args.reject { |(pred, _)| f.blocks.index(pred) < f.blocks.index(h) }.map(&:last) }
          # reach[p]: the header phis p's value depends on, through the loop body and other phis' back edges
          reach = phis.to_h { [_1, {}] }
          deps = ->(v, seen = {}) {
            next {} if !v.is_a?(Inst) || v.op == :const || v.op == :param || seen[v]
            seen[v] = true
            next({ v => true }.merge(reach[v])) if reach.key?(v)
            next {} if v.op == :phi
            v.args.map { |a| deps.(a.is_a?(Array) ? a[1] : a, seen) }.reduce({}) { _1.merge(_2) }
          }
          loop do
            grew = false
            phis.each do |p|
              d = back.(p).map { deps.(_1) }.reduce({}) { _1.merge(_2) }
              (grew = true; reach[p] = reach[p].merge(d)) if (d.keys - reach[p].keys).any?
            end
            break unless grew
          end
          # a phi the loop condition bounds (`while width < n`, n independent of it) stays an int
          bounded = ->(p) {
            c = h.term; cmp = c && c.op == :condbr && c.args[0].is_a?(Inst) && c.args[0].op == :cmp ? c.args[0] : nil
            next false unless cmp && %i[lt le gt ge].include?(cmp.cond)
            l, r = cmp.args
            (deps.(l)[p] && !deps.(r)[p]) || (deps.(r)[p] && !deps.(l)[p])
          }
          phis.each do |p|
            next if bounded.(p)
            back.(p).each do |v|
              next unless v.is_a?(Inst) && %i[add mul].include?(v.op)
              x, y = v.args
              next unless [x, y].all? { |o| of(f, o) == :int || o.equal?(p) } # a tagged or unknown operand: no big arithmetic to promote into
              hits = ->(o) { deps.(o)[p] }
              trivial = ->(o) { o.is_a?(Inst) && o.op == :const && [0, 1].include?(o.args[0]) }
              geometric = v.op == :add ? (hits.(x) && hits.(y)) : ((hits.(x) || hits.(y)) && !trivial.(x) && !trivial.(y))
              (p.ty = BIG; promoted = true) if geometric
            end
          end
        end
      end
      promoted
    end

    # an operator on a tagged scalar: the prelude dispatches on the tags.
    # cmp.eq/ne give a bool; the ordering compares and arithmetic give a :dyn
    # (Integer + Integer may be Float + ..., String + String is a String).
    DYN_OPS = { add: :__dyn_add, sub: :__dyn_sub, mul: :__dyn_mul, div: :__dyn_div, mod: :__dyn_mod,
                eq: :__dyn_eq, ne: :__dyn_ne, lt: :__dyn_lt, le: :__dyn_le, gt: :__dyn_gt, ge: :__dyn_ge }.freeze
    def self.dyn_op(f, i)
      name = i.op == :cmp ? DYN_OPS.fetch(i.cond) : DYN_OPS.fetch(i.op)
      fn = fn(name)
      fn.ptypes[0] = fn.ptypes[1] = :dyn
      i.op = :call; i.args = [fn, *i.args]; i.cond = nil
      i.ty = fn.rtype
    end

    # the user classes whose objects flow into a tagged (:dyn) slot somewhere in the program (so far): element
    # stores, fields, globals, arguments, returns, phis -- the places convert will box
    def self.boxed_user_classes
      names = {}
      @funcs_live.each do |g|
        g.all.each do |i|
          if i.op == :box then (classes_of(i.args[1]) || []).each { |cn| names[cn] = true }; next end
          if i.op == :phi
            next unless i.ty == :dyn
            i.args.each { |(_, v)| (classes_of(of(g, v)) || []).each { |cn| names[cn] = true } }
            next
          end
          each_flow(g, i) { |v, dest| (classes_of(of(g, v)) || []).each { |cn| names[cn] = true } if dest == :dyn && v.is_a?(Inst) }
        end
      end
      names.keys.flat_map { |cn| related(@classes[cn]) }.uniq.reject(&:closure)
    end

    # before `i`: branch on v being the nil word; the nil arm yields the String `nil_text`, the other arm what the
    # block builds in its block; the rest of i's block (from i on) continues at the join. Returns the join phi.
    # a call the types prove undefined: Ruby's NoMethodError, rescuable (the old brk trap was not)
    def self.no_method_error(i, msg)
      m = Inst.new(:sconst, [msg]); m.ty = :str; m.block = i.block
      i.block.insts.insert(i.block.insts.index(i), m)
      i.op = :call; i.args = [fn(:__raise_no_method), m]; i.ty = :nil
    end

    # a lambda called with the wrong number of arguments: the call becomes Ruby's ArgumentError
    def self.arity_error(f, i, given, expected)
      m = Inst.new(:sconst, ["wrong number of arguments (given #{given}, expected #{expected})"]); m.ty = :str; m.block = i.block
      i.block.insts.insert(i.block.insts.index(i), m)
      i.op = :call; i.args = [fn(:__raise_arg_error), m]; i.ty = :nil
    end

    HASH_VIA_PAIRS = %i[cycle zip take drop take_while drop_while each_cons each_slice first min max minmax sort tally uniq to_a entries reverse_each each_entry lazy chunk_while slice_when flat_map sum inject reduce find_index min_by max_by sort_by group_by partition each_with_index each_with_object].freeze
    PRELUDE_NILABLE = %i[MatchData].freeze # library classes whose methods commonly return nil instead of an instance (match misses)
    # what nil answers to a method the class lacks (NilClass's own), as a builder of the instruction in the nil arm
    def self.nil_answer(name, argc)
      case [name, argc]
      in [:to_a, 0] then ->(b) { n = Inst.new(:const, [0]).tap { _1.ty = :int; _1.block = b }; z = Inst.new(:const, [0]).tap { _1.ty = :nil; _1.block = b }; b.insts.push(n, z); a = Inst.new(:anew, [n, z]).tap { _1.ty = [:arr, :dyn]; _1.block = b }; b.insts << a; a }
      in [:to_s, 0] then ->(b) { Inst.new(:sconst, [""]).tap { _1.ty = :str; _1.block = b; b.insts << _1 } }
      in [:inspect, 0] then ->(b) { Inst.new(:sconst, ["nil"]).tap { _1.ty = :str; _1.block = b; b.insts << _1 } }
      in [:to_i, 0] then ->(b) { Inst.new(:const, [0]).tap { _1.ty = :int; _1.block = b; b.insts << _1 } }
      in [:nil?, 0] then ->(b) { Inst.new(:const, [1]).tap { _1.ty = :bool; _1.block = b; b.insts << _1 } }
      else nil
      end
    end

    # (nil_text nil: the nil arm is the block's result evaluated in the nil block -- used for `nil == x`: identity there, so the
    #  nil arm computes the same compare and i itself, the object arm, follows in the join block)
    def self.split_on_nil(f, i, v, nil_text)
      b = i.block; at = b.insts.index(i)
      rest = b.insts[at..]; b.insts = b.insts[0...at]
      nb = f.new_block(:isnil); ob = f.new_block(:notnil); jb = f.new_block(:niljoin)
      jb.insts = rest; rest.each { _1.block = jb }
      f.blocks.each { |bb| bb.phis.each { |p| p.args.map! { |(pred, x)| [pred.equal?(b) ? jb : pred, x] } } }
      z = Inst.new(:const, [0]); z.ty = :nil; b << z
      c = Inst.new(:cmp, [v, z], :eq); c.ty = :bool; b << c
      b << Inst.new(:condbr, [c, nb, ob])
      if nil_text
        s = Inst.new(:sconst, [nil_text]); s.ty = :str; nb << s; nb << Inst.new(:br, [jb])
        r = yield(ob); ob << Inst.new(:br, [jb])
        ph = jb.phi; ph.args = [[nb, s], [ob, r]]; ph.ty = :str
        ph
      else
        # nil arm: the block's compare; object arm: i (moved to its own block, its users see the phi)
        r = yield(nb); nb << Inst.new(:br, [jb])
        jb.insts.delete(i); i.block = ob; ob.insts << i; ob << Inst.new(:br, [jb])
        ph = jb.phi; ph.args = [[nb, r], [ob, i]]
        f.replace_uses(i, ph); ph.args = [[nb, r], [ob, i]]
        ph
      end
    end

    # `i` (an mcall on the tagged value `recv`) becomes a branch on the tag: an object (tag 8) is unboxed to the
    # set of user classes and the block's method call runs on it; anything else keeps `i` as the builtin path.
    #   before: ... i ...        after: ... condbr -> [dynobj: unbox; yield] / [dynelse: i] -> [dynjoin: phi; ...]
    def self.split_dyn_object(f, i, recv, users)
      b = i.block; at = b.insts.index(i)
      rest = b.insts[(at + 1)..]; b.insts = b.insts[0...at]
      ob = f.new_block(:dynobj); eb = f.new_block(:dynelse); jb = f.new_block(:dynjoin)
      jb.insts = rest; rest.each { _1.block = jb }
      f.blocks.each { |bb| bb.phis.each { |p| p.args.map! { |(pred, v)| [pred.equal?(b) ? jb : pred, v] } } } # edges out of b now leave from the join
      tg = Inst.new(:dyn_tag, [recv]); tg.ty = :int; b << tg
      eight = Inst.new(:const, [8]); eight.ty = :int; b << eight
      c = Inst.new(:cmp, [tg, eight], :eq); c.ty = :bool; b << c
      b << Inst.new(:condbr, [c, ob, eb])
      cs = users.map(&:name).sort
      un = Inst.new(:unbox, [recv, cs.size == 1 ? cs[0] : [:poly, cs]]); un.ty = cs.size == 1 ? cs[0] : [:poly, cs]; ob << un
      users.each { |k| related(k).each { _1.tagged = true; _1.boxed = true } }
      r1 = yield(un, ob)
      ob << Inst.new(:br, [jb])
      i.block = eb; i.dyn_split = true; eb.insts << i; eb << Inst.new(:br, [jb])
      ph = jb.phi; ph.args = [[ob, r1], [eb, i]]
      f.replace_uses(i, ph); ph.args = [[ob, r1], [eb, i]] # replace_uses touched the phi's own operand
      ph
    end

    # puts/p/inspect of a tagged scalar: the prelude dispatches on the tag
    def self.dyn_print(f, i)
      mname = i.op == :inspect_v || i.op == :p_v ? :inspect : :to_s
      name = mname == :inspect ? :__dyn_inspect : :__dyn_to_s
      fn = fn(name)
      v = i.args[0]
      c = Inst.new(:call, [fn, v]); c.block = i.block; c.ty = :str
      i.block.insts.insert(i.block.insts.index(i), c)
      if i.op == :inspect_v then i.op = :nop; i.args = [c]; i.ty = :str # the value itself is the string
      else i.args = [c]; i.op = i.op == :print_v ? :print_str : :puts_str end
    end

    # inspect of one value, by type: int -> to_s, float -> __float_to_s, str -> __quote
    def self.inspect_v(f, i)
      t = of(f, i.args[0])
      case t
      when :str then i.op = :call; i.args = [fn(:__quote), i.args[0]]
      when :float then i.op = :call; i.args = [fn(:__float_to_s), i.args[0]]
      when :int then i.op = :itos
      when :int? then i.op = :call; i.args = [fn(:__opt_inspect), i.args[0]]
      when :bool then i.op = :bool_to_s
      when :nil
        # :nil as a joined type can still widen (an arm whose type has not arrived yet joins as
        # nil); only a literal nil is certainly nil
        all_nil_elem = i.args[0].op == :aget && @settled && (ct = of(f, i.args[0].args[0])) && arr(ct) && ct[1] == :nil && i.args[0].args[0].is_a?(Inst) && literal_origin?(i.args[0].args[0]) && !mixed_literal?(i.args[0].args[0]) && all_nil_literal?(i.args[0].args[0]) # an element of an all-nil literal ([nil, nil])
        nil_field = @settled && %i[fld_get gget].include?(i.args[0].op) # a field / global that is nil wherever it is written, after the fixpoint
        return unless all_nil_elem || nil_field || i.args[0].op == :const || i.args[0].op == :phi && i.args[0].args.all? { |(_, v)| v.op == :const && v.ty == :nil }
        i.op = :sconst; i.args = ["nil"]
      when :sym then i.op = :call; i.args = [fn(:__sym_inspect), i.args[0]]
      else
        if arr(t) then i.op = :call; i.args = [fn(:__arr_inspect), i.args[0]]
        elsif hsh(t) then i.op = :call; i.args = [fn(t[1] == :sym ? :__hash_inspect_sym : t[1] == :dyn ? :__hash_inspect_dyn : :__hash_inspect), i.args[0]]
        elsif (cs = classes_of(t)) # a user object: its inspect (or to_s) if defined, else #<Klass>
          want = cs.any? { @classes[_1].find_method(:inspect) } ? :inspect : (cs.any? { @classes[_1].find_method(:to_s) } ? :to_s : nil)
          if want then i.op = :mcall; i.args = [want, i.args[0]]; i.ty = nil; bind(f, i); i.ty = :str
          else i.op = :sconst; i.args = ["#<#{cs.first}>"]; i.ty = :str end
        else raise "inspect of #{t.inspect} not supported" end
      end
    end

    # :mcall name, recv, args -> :call Func / :fld_get / :fld_set
    BIG_INTARR_RESULTS = %i[__big_digits __big_twos __big_divmod __big_coerce __big_gcdlcm].freeze # __big_ functions whose arrays are not Bignums
    BIG_METHODS = { even?: [:__big_even_p, :bool], odd?: [:__big_odd_p, :bool], zero?: [:__big_zero_p, :bool], negative?: [:__big_negative_p, :bool],
                    abs: [:__big_abs, :big], magnitude: [:__big_abs, :big], :-@ => [:__big_neg, :big], :~ => [:__big_not, :big], to_s: [:__big_to_s, :str], inspect: [:__big_to_s, :str],
                    to_i: [nil, :big], to_int: [nil, :big], to_f: [:__big_to_f, :float], hash: [:__big_hash, :int], bit_length: [:__big_bit_length, :int], size: [:__big_size, :int],
                    pred: [:__big_pred, :big], succ: [:__big_succ, :big], next: [:__big_succ, :big], integer?: [nil, :true], finite?: [nil, :true], infinite?: [nil, :nil], nan?: [nil, :false],
                    gcd: [:__big_gcd, :big], lcm: [:__big_lcm, :big], fdiv: [:__big_fdiv, :float], divmod: [:__big_divmod, :bigarr], remainder: [:__big_remainder, :big], pow: [:__big_pow, :big],
                    div: [:__big_div, :big], modulo: [:__big_mod, :big], "<=>": [:__big_cmp, :int], digits: [:__big_digits, :intarr], coerce: [:__big_coerce, :bigarr], eql?: [:__big_eq, :bool] }.freeze
    def self.bind(f, i)
      name, recv, *args = i.args
      t = of(f, recv)
      if name == :resume && args.size > 1
        return unless @settled && !provisional?(f, recv)
        raise "Fiber#resume accepts at most one value" if classes_of(t)&.include?(:Fiber)
      end
      # an element read whose container is still being typed: a scalar type now may widen to dyn (a mixed array);
      # binding to the scalar's method would be irreversible, so wait (the settled round decides)
      return if !@settled && %i[aget hget hval_at apop].include?(recv.op) && %i[sym bool nil float].include?(t) && (ct = of(f, recv.args[0])) && (arr(ct) || hsh(ct)) && !prelude?(f)
      if %i[int int?].include?(t) && args.size == 1 && big?(of(f, args[0])) && %i[gcd lcm fdiv divmod remainder div modulo pow eql? coerce].include?(name) # 6.lcm(bignum): the receiver lifted
        recv = coerce(f, i.block, i, recv, BIG); i.args[1] = recv; t = BIG
      end
      if name == :__isqrt_of && t then i.op = :call; i.args = [fn(big?(t) ? :__big_isqrt : :__num_isqrt), recv]; i.ty = big?(t) ? BIG : :int; return end
      # Modular products may overflow even when every operand fits in an Integer register.
      # Choose the representation only after receiver and argument types settle.
      if (t == :int || big?(t)) && name == :pow && args.size == 2 && @settled
        et = of(f, args[0]); mt = of(f, args[1])
        return unless et && mt
        if et == :int && (mt == :int || big?(mt))
          base = big?(t) ? recv : coerce(f, i.block, i, recv, BIG)
          modulus = big?(mt) ? args[1] : coerce(f, i.block, i, args[1], BIG)
          i.op = :call; i.args = [fn(:__big_pow_mod), base, args[0], modulus]; i.ty = BIG
          return
        end
      end
      if big?(t) && name == :to_s && args.size == 1 then i.op = :call; i.args = [fn(:__big_to_s1), recv, args[0]]; i.ty = :str; return end # a Bignum in a base
      if big?(t) && (bm = BIG_METHODS[name]) && (bm[0].nil? || args.size <= 1) # a method on a Bignum: the prelude's
        callee, rt = bm
        if callee.nil?
          case rt
          when :big then i.op = :nop; i.args = [recv]; i.ty = BIG
          when :true then i.op = :const; i.args = [1]; i.ty = :bool
          when :false then i.op = :const; i.args = [0]; i.ty = :bool
          when :nil then i.op = :const; i.args = [0]; i.ty = :nil
          end
          return
        end
        if name == :digits && args.empty? then args = [Inst.new(:const, [10]).tap { _1.ty = :int; _1.block = i.block; i.block.insts.insert(i.block.insts.index(i), _1) }] end
        if %i[gcd lcm divmod remainder div modulo <=> eql? coerce fdiv].include?(name) # a binary op: the argument lifted to BIG; <=> with a non-integer is nil
          at = of(f, args[0]); return unless at
          if name == :<=> && !(%i[int int? float].include?(at) || big?(at)) then i.op = :const; i.args = [0]; i.ty = :nil; return end
          if name == :eql? && !big?(at) && !%i[int int?].include?(at) then i.op = :const; i.args = [0]; i.ty = :bool; return end
          if at == :float # bignum <=> float / bignum.fdiv(float): through the float value
            bf = Inst.new(:call, [fn(:__big_to_f), recv]); bf.ty = :float; bf.block = i.block; i.block.insts.insert(i.block.insts.index(i), bf)
            if name == :<=> then i.op = :call; i.args = [fn(:__num_spaceship), bf, args[0]]; i.ty = :int
            elsif name == :fdiv then i.op = :div; i.args = [bf, args[0]]; i.ty = :float
            else i.op = :call; i.args = [fn(:__raise_type_error), Inst.new(:sconst, ["Float can't be coerced into Integer"]).tap { _1.ty = :str; _1.block = i.block; i.block.insts.insert(i.block.insts.index(i), _1) }]; i.ty = :nil end
            return
          end
          args[0] = coerce(f, i.block, i, args[0], BIG) unless big?(at)
        end
        i.op = :call; i.args = [fn(callee), recv, *args]
        i.ty = case rt when :big then BIG when :bigarr then [:arr, BIG] when :intarr then [:arr, :int] else rt end
        return
      end
      if name == :class && args.empty? && t == :dyn then i.op = :call; i.args = [fn(:__dyn_class_name), recv]; i.ty = :str; return end
      if %i[object_id __id__].include?(name) && args.empty? && t && !(classes_of(t) && classes_of(t).any? { @classes[_1].find_method(name) }) # identity: the word itself (a fixnum's value doubled plus one, as CRuby)
        if %i[int int?].include?(t) then one = Inst.new(:const, [1]).tap { _1.ty = :int; _1.block = i.block; i.block.insts.insert(i.block.insts.index(i), _1) }
          dbl = Inst.new(:add, [recv, recv]).tap { _1.ty = :int; _1.block = i.block; i.block.insts.insert(i.block.insts.index(i), _1) }
          i.op = :add; i.args = [dbl, one]; i.ty = :int; return end
        i.op = :handle; i.args = [recv]; i.ty = :int; return
      end
      if name == :equal? && args.size == 1 && t && !(classes_of(t) && classes_of(t).any? { @classes[_1].find_method(name) }) # the same object: the same word
        return unless @settled # a provisional nil return can still become a heap object
        at = of(f, args[0]); return unless at
        if %i[int int? float str sym nil bool].include?(t) && t != at && at != :dyn then i.op = :const; i.args = [0]; i.ty = :bool; return end
        l = Inst.new(:handle, [recv]).tap { _1.ty = :int; _1.block = i.block; i.block.insts.insert(i.block.insts.index(i), _1) }
        r = Inst.new(:handle, [args[0]]).tap { _1.ty = :int; _1.block = i.block; i.block.insts.insert(i.block.insts.index(i), _1) }
        i.op = :cmp; i.args = [l, r]; i.cond = :eq; i.ty = :bool; return
      end
      if %i[=~ match match? !~].include?(name) && args.size == 1 && of(f, args[0]) == :nil && @settled # `s =~ nil` in a branch the guard rules out: nil (never a match)
        i.op = :const; i.args = [0]; i.ty = name == :!~ ? :bool : :nil; return
      end
      if %i[=~ match match? !~].include?(name) && args.size == 1 && t == :str && (at = of(f, args[0]))
        if at == :Regexp # s =~ re with re a value typed late (a parameter)
          case name
          when :=~ then i.op = :call; i.args = [fn(:__str_index_re), recv, args[0]]; i.ty = nil
          when :match then i.op = :call; i.args = [fn(:__str_match_re), recv, args[0]]; i.ty = nil
          when :match? then i.op = :call; i.args = [fn(:__str_match_p_re), recv, args[0]]; i.ty = :bool
          when :!~ then i.op = :call; i.args = [fn(:__str_not_match_re), recv, args[0]]; i.ty = :bool
          end
          return
        elsif at == :str && @settled && name == :=~ # "s" =~ "t": TypeError in Ruby (a guarded branch that is never taken)
          i.op = :call; i.args = [fn(:__raise_type_error), Inst.new(:sconst, ["wrong argument type String (expected Regexp)"]).tap { _1.ty = :str; _1.block = i.block; i.block.insts.insert(i.block.insts.index(i), _1) }]; i.ty = :nil; return
        end
      end
      if name == :__ancestors_of && args.empty? && t # obj.class.ancestors: the table row for the object's class id
        return unless @settled
        cid = if classes_of(t) && classes_of(t).size == 1 && !@classes[classes_of(t)[0]].tagged then Inst.new(:const, [@classes[classes_of(t)[0]].id]).tap { _1.ty = :int }
              elsif classes_of(t) then Inst.new(:class_id, [recv]).tap { _1.ty = :int }
              else nil end
        return unless cid
        cid.block = i.block; i.block.insts.insert(i.block.insts.index(i), cid)
        tab = Inst.new(:gget, [:CLASS_ANCESTORS]); tab.ty = [:arr, [:arr, :str]]; tab.block = i.block; i.block.insts.insert(i.block.insts.index(i), tab)
        @consts[:CLASS_ANCESTORS] ||= [:arr, [:arr, :str]]
        i.op = :aget; i.args = [tab, cid]; i.ty = [:arr, :str]; return
      end
      # an operator guessed to be an object's method (the pre-typing misjudged the receiver): the builtin operation
      if args.size == 1 && (ar = { :+ => :add, :- => :sub, :* => :mul, :/ => :div, :% => :mod, :< => :lt, :<= => :le, :> => :gt, :>= => :ge }[name]) && (%i[int int? float dyn].include?(t) || (classes_of(t) && classes_of(t).none? { @classes[_1].find_method(name) }))
        # a dyn, or a class set with no such operator: a field read whose type is still provisional (the int has not arrived yet) -- wait; settled, the builtin operation
        return if classes_of(t) && !@settled
        if %i[lt le gt ge].include?(ar) then i.op = :cmp; i.cond = ar else i.op = ar end
        i.args = [recv, args[0]]; i.ty = nil; return
      end
      if name == :+ && args.size == 1 && t == :str then i.op = :scat; i.args = [recv, args[0]]; i.ty = :str; return end
      if %i[inspect to_s].include?(name) && args.empty? && t == :int? && !prelude?(f) then i.op = :call; i.args = [fn(name == :inspect ? :__opt_inspect : :__opt_to_s), recv]; i.ty = :str; return end # a nullable int: nil or the digits (user code; the prelude narrows its own)
      if name == :integer? && args.empty? && %i[int int? float].include?(t) then i.op = :const; i.args = [t == :float ? 0 : 1]; i.ty = :bool; return end
      if name == :coerce && args.size == 1 && t == :float && (at = of(f, args[0])) && %i[int float].include?(at) then i.op = :call; i.args = [fn(:__float_coerce), recv, args[0]]; i.ty = [:arr, :float]; return end
      if name == :class && args.empty? && big?(t) then i.op = :sconst; i.args = ["Integer"]; i.ty = :str; return end
      if name == :class && args.empty? && t == :int? && @settled && !provisional?(f, recv)
        assume_type(f, i, recv)
        i.op = :call; i.args = [fn(:__opt_class_name), recv]; i.ty = :str; return
      end # Integer or NilClass by the sentinel
      if name == :class && args.empty? && (cn = { int: "Integer", float: "Float", str: "String", sym: "Symbol", bool: "TrueClass", nil: "NilClass" }[t] || (arr(t) && "Array") || (hsh(t) && "Hash"))
        return if t == :bool || t == :nil && recv.op != :const # true/false share a type; a joined nil may still widen
        return if !@settled && %i[aget hget hval_at idx phi apop].include?(recv.op) # an element may still widen to dyn
        i.op = :sconst; i.args = [cn]; i.ty = :str; return
      end
      if t == :str && args.empty? && name == :name then i.op = :nop; i.args = [recv]; i.ty = :str; return end # a class value is its name (no class objects at run time)
      if (k = @classes[t]) && k.closure && k.method_of && args.empty? && %i[arity name owner receiver to_proc unbind lambda? parameters].include?(name)
        owner, mname, nparams, recv_local = k.method_of
        case name
        when :arity then i.op = :const; i.args = [nparams]; i.ty = :int
        when :name then i.op = :const; i.args = [@lower.sym_id(mname.to_s)]; i.ty = :sym
        when :owner then i.op = :sconst; i.args = [owner.to_s]; i.ty = :str # classes are names at run time
        when :to_proc, :unbind then i.op = :nop; i.args = [recv]; i.ty = t # the same callable
        when :lambda? then i.op = :const; i.args = [1]; i.ty = :bool
        when :receiver
          return unless recv_local # a bare method(:m): self is not held
          f_ = Inst.new(:fld_get, [recv, k.ivar(:"@#{recv_local}")]); f_.ty = ivar_type(k.name, k.ivar(:"@#{recv_local}")); f_.block = i.block; i.block.insts.insert(i.block.insts.index(i), f_)
          i.op = :nop; i.args = [f_]; i.ty = f_.ty
        when :parameters then return
        end
        return
      end
      if (k = @classes[t]) && k.closure && k.method_of && name == :bind && args.size == 1 then i.op = :nop; i.args = [recv]; i.ty = t; return end # unbind.bind(obj): the object is the captured receiver already
      if (k = @classes[t]) && k.closure && args.empty? && %i[arity lambda? parameters curry].include?(name) && (cf = k.methods[:call])
        case name
        when :arity # a lambda: -(required+1) with optionals or *rest; a proc: -(required+1) only with *rest, else the required count
          req = k.arity_info ? k.arity_info[:required] : cf.params.size - 1 - (cf.rest ? 1 : 0)
          opt = k.arity_info ? k.arity_info[:optional] : 0
          neg = cf.rest || (cf.strict_arity && opt > 0)
          i.op = :const; i.args = [neg ? -req - 1 : (cf.strict_arity ? req : (k.arity_info ? req : cf.params.size - 1))]; i.ty = :int; return
        when :lambda? then i.op = :const; i.args = [cf.strict_arity ? 1 : 0]; i.ty = :bool; return
        else return
        end
      end
      if t == :dyn && args.empty? && %i[to_s inspect].include?(name)
        # user classes defining to_s/inspect may be behind the tag: tag 8 (object) dispatches to them, anything else is the builtin
        return unless @settled # the set of such classes must be final
        users = boxed_user_classes.select { |k| k.find_method(name) }
        if users.any? && !i.dyn_split
          split_dyn_object(f, i, recv, users) { |un, ib| m = Inst.new(:mcall, [name, un]); m.block = ib; ib.insts << m; m }
          return
        end
        i.op = :call; i.args = [fn(name == :to_s ? :__dyn_to_s : :__dyn_inspect), recv]; i.ty = :str; return
      end
      if t == :dyn && args.empty? && name == :to_sym then i.op = :call; i.args = [fn(:__dyn_sym), recv]; i.ty = :sym; return end
      if t == :dyn && args.empty? && name == :to_i then i.op = :call; i.args = [fn(:__dyn_to_i), recv]; i.ty = :int; return end
      if t == :dyn && args.empty? && name == :to_f then i.op = :call; i.args = [fn(:__dyn_to_f), recv]; i.ty = :float; return end
      if name == :class && args.empty? && classes_of(t) && classes_of(t).none? { @classes[_1].find_method(:class) } # the class's name, as a String (no class objects at run time)
        return unless @settled # the set may still widen (an exception value joins every raise in the program)
        if classes_of(t).size == 1 && !@classes[classes_of(t)[0]].tagged && related(@classes[classes_of(t)[0]]).size == 1 then i.op = :sconst; i.args = [classes_of(t)[0].to_s]; i.ty = :str; return end # inherited receivers may widen when a later-discovered raise is typed
        classes_of(t).each { |cn| related(@classes[cn]).each { _1.tagged = true } }
        cid = Inst.new(:class_id, [recv]); cid.ty = :int; cid.block = i.block; i.block.insts.insert(i.block.insts.index(i), cid)
        i.op = :call; i.args = [fn(:__class_name), cid]; i.ty = :str; return
      end
      if poly?(t) # one arm per class: [klass, kind, payload]; a class without the method traps if reached
        # A provisional class set can still acquire a scalar and become :dyn.
        return unless @settled && !provisional?(f, recv)
        if %i[to_s inspect].include?(name) && args.empty? && t[1].none? { @classes[_1].find_method(name) } # Object's default: #<Klass>, by class id
          return unless @settled || recv.op != :fld_get # the field may still widen to dyn
          # the slot may hold nil (the 0 word): "nil"/"" then, else #<Klass> by class id
          split_on_nil(f, i, recv, name == :inspect ? "nil" : "") do |ob|
            cid = Inst.new(:class_id, [recv]); cid.ty = :int; cid.block = ob; ob.insts << cid
            c = Inst.new(:call, [fn(:__obj_default_inspect), cid]); c.ty = :str; c.block = ob; ob.insts << c; c
          end
          i.op = :nop; i.args = [i.block.phis.last || recv]; i.ty = :str
          return
        end
        arms = t[1].map { |c| [@classes[c], *resolve(@classes[c], name, args.size, trap_missing: true)] }
        if name == :== && args.size == 1 && classes_of(of(f, args[0]))
          return unless @settled
          # Object#== is identity when this class has no override, even when
          # another class sharing the slot supplies a custom equality method.
          arms = arms.map { |klass, kind, payload| [klass, kind == :trap ? :identity : kind, payload] }
        end
        if arms.all? { |(_, kind, _)| kind == :trap }
          return unless @settled # a field read whose set is provisional (a tagged scalar may still arrive and make it dyn): wait
          # none of the classes has it: Ruby's NoMethodError if this ever runs (a shim's unused matcher, dead code typed anyway)
          no_method_error(i, "undefined method '#{name}' for an instance of #{t[1].join('/')}"); return
          i.op = :const; i.args = [0]; i.ty = :nil; return
        end
        if arms.all? { |(_, kind, payload)| kind == :call && payload.equal?(arms[0][2]) } # one function for the whole set: no dispatch needed
          i.op = :call; i.args = [arms[0][2], recv, *args]; return
        end
        if arms.all? { |(_, kind, payload)| kind == :fld_get && payload == arms[0][2] } then i.op = :fld_get; i.args = [recv, arms[0][2]]; return end # one layout for the field
        i.op = :pcall; i.args = [arms, recv, *args]
        return
      end
      if name == :value && args.empty? && !(t.is_a?(Symbol) && @classes[t]) && !poly?(t) && t
        return unless @settled && !provisional?(f, recv) # a provisional scalar receiver may still become a Thread
        assume_type(f, i, recv)
        i.op = :nop; i.args = [recv]; i.ty = t; return # a finished Thread is its value (threads run at Thread.new)
      end
      if t == :int && (fn = fnq(:"__fd_#{name}")) # a file descriptor is an Integer: fd.puts, fd.write, fd.close
        i.op = :call; i.args = [fn, recv, *args]; return
      end
      if name == :<=> && arr(t) && args.size == 1 && !big?(t) # [1, 2] <=> [1, 3]: element-wise, nil for unlike shapes
        at = of(f, args[0]); return unless at
        if arr(at) then i.op = :call; i.args = [fn(:__arr_spaceship), recv, args[0]]; i.ty = :int?; return
        elsif at != :dyn then i.op = :const; i.args = [0]; i.ty = :nil; return end
      end
      if name == :<=> && (t == :int || t == :str || t == :float || t == :int?)
        t = :int if t == :int?
        at = of(f, args[0])
        return unless at # the argument's type decides the callee
        if t != :str && big?(at) # 1 <=> bignum: through the Bignum compare
          l = coerce(f, i.block, i, recv, BIG); i.op = :call; i.args = [fn(:__big_cmp), l, args[0]]; i.ty = :int; return
        end
        if at != :dyn && !(t == :str ? at == :str : %i[int float int?].include?(at)) # 1 <=> "a": nil (not comparable)
          i.op = :const; i.args = [0]; i.ty = :nil; return
        end
        i.op = :call; i.args = [fn(t == :str ? :__str_spaceship : :__num_spaceship), recv, *args]; return
      end
      if !@settled && %i[int int? float str bool sym].include?(t) && @lower.user_family_defs&.include?(:"__nil_#{name}")
        # Discover both pending targets before settled rewrites can commit shared field types.
        family = %i[int int? float].include?(t) ? "num" : t.to_s
        [[family, t == :int? ? :int : t], ["nil", :nil]].each do |fm, receiver_type|
          next unless (callee = prelude_method(fm, name, args.size))
          [receiver_type, *args.map { of(f, _1) }].each_with_index do |type, k|
            callee.ptypes[k] = join(callee.ptypes[k], type) if type
          end
        end
      end
      return if %i[int float str bool sym].include?(t) && !@settled && @lower.user_family_defs&.include?(:"__nil_#{name}") && %i[phi param aget hget call].include?(recv.op) # a `class NilClass` def of this name exists: the receiver may still turn nullable -- wait
      if t == :int? && !i.dyn_split && @lower.user_family_defs&.include?(:"__nil_#{name}") && (nf = prelude_method("nil", name, args.size)) # a nullable int calling a user `class NilClass` def: the sentinel decides
        return unless @settled # (wait: the receiver may still narrow)
        i.dyn_split = true
        b = i.block; at = b.insts.index(i)
        rest = b.insts[at..]; b.insts = b.insts[0...at]
        nb = f.new_block(:isnil); ob = f.new_block(:notnil); jb = f.new_block(:niljoin)
        jb.insts = rest; rest.each { _1.block = jb }
        f.blocks.each { |bb| bb.phis.each { |p| p.args.map! { |(pred, x)| [pred.equal?(b) ? jb : pred, x] } } }
        sentinel = Inst.new(:const, [INT_NIL]); sentinel.ty = :int; sentinel.block = b; b << sentinel
        c = Inst.new(:cmp, [recv, sentinel], :eq); c.ty = :bool; c.block = b; b << c
        b << Inst.new(:condbr, [c, nb, ob]).tap { _1.block = b }
        z = Inst.new(:const, [0]); z.ty = :nil; z.block = nb; nb << z
        nc = Inst.new(:call, [nf, z, *args]); nc.block = nb; nb << nc; nb << Inst.new(:br, [jb]).tap { _1.block = nb }
        jb.insts.delete(i); i.block = ob; ob.insts << i; ob << Inst.new(:br, [jb]).tap { _1.block = ob }
        i.args[1] = Inst.new(:nop, [recv]).tap { _1.ty = :int; _1.block = ob; ob.insts.insert(0, _1) } # the integer arm: a plain int
        ph = jb.phi; ph.args = [[nb, nc], [ob, i]]
        f.replace_uses(i, ph); ph.args = [[nb, nc], [ob, i]]
        return
      end
      t = :int if t == :int? # a nullable int used as a receiver: nil would have raised
      if name == :frozen? && args.empty? && t && !(classes_of(t) && classes_of(t).any? { @classes[_1].find_method(name) }) # respect actual class methods before the builtin answer
        return unless @settled && !provisional?(f, recv)
        if @lower&.native_registry&.source_values? && (t == :str || arr(t))
          assume_type(f, i, recv)
          handle = Inst.new(:handle, [recv]); handle.ty = :int; handle.block = i.block
          i.block.insts.insert(i.block.insts.index(i), handle)
          i.op = :call; i.args = [fn(:__source_value_frozen), handle]; i.ty = nil
          return
        end
        if @lower&.native_registry&.source_values? && !%i[int int? float sym bool nil].include?(t)
          raise "frozen? through unsupported source-value representation: #{t.inspect}"
        end
        if t == :dyn
          raise "frozen? on dynamic receiver unsupported"
        end
        assume_type(f, i, recv)
        i.op = :const; i.args = [%i[int int? float sym nil bool].include?(t) ? 1 : 0]; i.ty = :bool; return
      end
      if %i[freeze dup clone itself].include?(name) && args.empty? && t && !(classes_of(t) && classes_of(t).any? { @classes[_1].find_method(name) })
        # freeze: accepted, no effect (no frozen bit); dup/clone of a scalar or object: the same value (copying an object is not supported); itself
        if %i[dup clone].include?(name) && (members = classes_of(t)) && members.all? { @classes[_1].immutable }
          return unless @settled && !provisional?(f, recv)
          assume_type(f, i, recv)
          i.op = :nop; i.args = [recv]; i.ty = t; i.identity_nop = true
          return
        end
        if %i[dup clone].include?(name) && classes_of(t)
          return unless @settled && !provisional?(f, recv)
          assume_type(f, i, recv)
          message = "dup/clone of an object: not supported (every object is shared)"
          string = Inst.new(:sconst, [message])
          string.ty = :str; string.block = i.block
          i.block.insts.insert(i.block.insts.index(i), string)
          i.op = :call; i.args = [fn(:__raise_type_error), string]
          i.load_refusal = message
          return
        end
        if %i[dup clone].include?(name) && t == :dyn then i.op = :call; i.args = [fn(:__dyn_dup), recv]; i.ty = :dyn; return end
        if @lower&.native_registry&.source_values? && %i[dup clone].include?(name) && (arr(t) || t == :str || t == :strbuf) && f.name != :__source_usascii_string
          raise "copying source-initializer String/Array values unsupported"
        end
        if %i[dup clone].include?(name) && (arr(t) || hsh(t) || t == :str) # the prelude copies
          fm = t == :str ? "str" : arr(t) ? "arr" : "hash"
          i.op = :call; i.args = [prelude_method(fm, :dup, 0) || fn(:"__#{fm}_dup"), recv]; i.routed = name; return
        end
        if %i[dup clone].include?(name)
          return unless @settled && !provisional?(f, recv)
          assume_type(f, i, recv)
        end
        i.op = :nop; i.args = [recv]; i.identity_nop = true; i.ty = t; return
      end
      # builtin methods that are ops when the receiver's kind was known at lowering; here by type
      if args.empty?
        case [t, name]
        in [:str | [:arr, *], :length | :size | :bytesize] then i.op = :alen; i.args = [recv]; return
        in [:int, :to_i] then i.op = :nop; i.args = [recv]; i.ty = :int; return
        in [:sym, :to_s] then i.op = :call; i.args = [fn(:__sym_name), recv]; i.ty = :str; return
        in [:str, :to_sym] then i.op = :call; i.args = [fn(:__str_to_sym), recv]; i.ty = :sym; return
        in [:sym, :to_sym] then i.op = :nop; i.args = [recv]; i.ty = :sym; return
        in [:sym, :inspect] then i.op = :call; i.args = [fn(:__sym_inspect), recv]; i.ty = :str; return
        in [:sym, :length | :size | :upcase | :downcase | :capitalize | :succ | :next | :empty?] # Symbol methods through the name
          nm = Inst.new(:call, [fn(:__sym_name), recv]); nm.ty = :str; nm.block = i.block; i.block.insts.insert(i.block.insts.index(i), nm)
          if %i[length size].include?(name) then i.op = :alen; i.args = [nm]; i.ty = :int; return end
          if name == :empty? then i.op = :call; i.args = [fn(:__str_empty_p), nm]; i.ty = :bool; return end
          r = Inst.new(:call, [fn(:"__str_#{name == :next ? :succ : name}"), nm]); r.ty = :str; r.block = i.block; i.block.insts.insert(i.block.insts.index(i), r)
          i.op = :call; i.args = [fn(:__str_to_sym), r]; i.ty = :sym; return
        in [:nil, :to_a] then i.op = :anew; i.args = [(z = Inst.new(:const, [0]); z.ty = :int; z.block = i.block; i.block.insts.insert(i.block.insts.index(i), z); z), z]; i.ty = [:arr, :dyn]; return
        in [:nil, :to_i] then i.op = :const; i.args = [0]; i.ty = :int; return
        in [:nil, :to_f] then i.op = :fconst; i.args = [0.0]; i.ty = :float; return
        in [:nil, :to_s | :inspect] if recv.op == :const then i.op = :sconst; i.args = [name == :to_s ? "" : "nil"]; i.ty = :str; return # a literal nil only: a parameter's nil may still widen
        in [:int, :to_f] then i.op = :itof; i.args = [recv]; i.ty = :float; return
        in [:float, :to_i] then i.op = :to_i; i.args = [recv]; i.ty = :int; return
        in [:float, :to_f] then i.op = :nop; i.args = [recv]; i.ty = :float; return
        in [:str, :to_i] then i.op = :stoi; i.args = [recv]; i.ty = :int; return
        in [:str, :to_s] then i.op = :str_or_empty; i.args = [recv]; i.ty = :str; return # a nil in a String slot is the 0 word: its to_s is ""
        in [:float, :to_s] then (return unless @settled || recv.op != :aget && recv.op != :hget && recv.op != :phi); i.op = :call; i.args = [fn(:__float_to_s), recv]; i.ty = :str; return # an element's type may still widen
        in [:int, :chr] then i.op = :chr; i.args = [recv]; i.ty = :str; return
        in [[:arr, *], :pop] then i.op = :apop; i.args = [recv]; return
        else nil
        end
      end
      if t == :int && name == :to_s && args.empty? then i.op = :itos; i.args = [recv]; return end
      if t == :dyn && @lower.object_def_names&.include?(name) && (of_ = prelude_method("obj", name, args.size)) # a `class Object` def on a tagged value: the obj family takes the tagged value itself
        i.op = :call; i.args = [of_, recv, *args]; i.ty = nil; of_.ptypes[0] = :dyn; return
      end
      if t == :dyn && %i[== != eql? equal? hash].include?(name) # equality on a tagged value: the tag decides (a user == only when the object arm is reached)
        if name == :== && args.size == 1
          users = boxed_user_classes.select { |k| k.find_method(:==) }
          if users.any? && !i.dyn_split && @settled
            split_dyn_object(f, i, recv, users) { |un, ob| m = Inst.new(:mcall, [:==, un, args[0]]); m.block = ob; ob.insts << m; m }
            return
          end
          return unless @settled || users.empty?
          i.op = :cmp; i.args = [recv, args[0]]; i.cond = :eq; i.ty = nil; return # Types' cmp on dyn: __dyn_eq
        end
        if name == :!= && args.size == 1 then i.op = :cmp; i.args = [recv, args[0]]; i.cond = :ne; i.ty = nil; return end
        return
      end
      if t == :dyn && (cands = @classes.values.select { |k| k.closure ? name == :call : (k.find_method(name) || k.find_reader(name) || k.find_writer(name)) }).any? && !%i[str arr hash num].any? { |fm| prelude_method(fm, name, args.size) }
        # a method of user classes on a tagged value: the object (tag 8, class id in word 0), dispatched over the classes defining it
        cs = cands.map(&:name).sort
        un = Inst.new(:unbox, [recv, cs.size == 1 ? cs[0] : [:poly, cs]]); un.ty = cs.size == 1 ? cs[0] : [:poly, cs]; un.block = i.block
        i.block.insts.insert(i.block.insts.index(i), un)
        cands.each { |k| related(k).each { _1.tagged = true; _1.boxed = true } }
        i.args[1] = un; return bind(f, i)
      end
      if t == :dyn && name == :slice_range && args.size == 3 then i.op = :call; i.args = [fn(:__dyn_slice_range), recv, *args]; return end
      if t == :dyn && args.size == 1 && %i[include? join first last].include?(name) && (dh = fnq(:"__dyn_#{name.to_s.sub('?', '_p')}#{%i[first last].include?(name) ? 1 : ''}"))
        i.op = :call; i.args = [dh, recv, args[0]]; return # the tag picks the family at run time
      end
      if t == :dyn && %i[sum min max sort uniq join length size first last reverse flatten compact each map select reject include? empty? count keys values any? all? none? one?].include?(name)
        # a container method on a tagged value: the container families both define it, so the
        # tag decides at run time (array or hash) and the typed method runs on what comes out
        fams = %w[arr hash].select { |fm| prelude_method(fm, name, args.size) }
        if fams.size >= 1 && args.empty?
          c = Inst.new(:call, [fn(:__dyn_arr), recv]); c.ty = [:arr, :dyn]; c.block = i.block
          i.block.insts.insert(i.block.insts.index(i), c)
          i.op = :call; i.args = [prelude_method("arr", name, 0) || fn(:"__arr_#{name}"), c]; return
        end
      end
      if t == :dyn # a method on a tagged value: if exactly one builtin family defines it, unbox (trapping on a wrong tag) and call
        fams = %w[str arr hash num].select { |fm| prelude_method(fm, name, args.size) }
        fams = ["str"] if fams.empty? && %i[length size upcase downcase].include?(name)
        if fams.size == 1
          fm = fams[0]
          un = Inst.new(:call, [fn(:"__dyn_#{fm == 'num' ? 'int' : fm}"), recv]); un.ty = { "str" => :str, "arr" => [:arr, :dyn], "hash" => [:hash, :dyn, :dyn], "num" => :int }[fm]; un.block = i.block
          i.block.insts.insert(i.block.insts.index(i), un)
          pm = prelude_method(fm, name, args.size); i.op = :call; i.args = [pm, un, *args, *default_args(pm, i, args.size)]; return
        end
      end
      # prelude methods by family and name (__hash_x, __num_x, __str_x, __arr_x); an arity-suffixed
      # sibling (__arr_last1) serves a call with that many arguments, since defaults cannot be typed here
      if arr(t) && t[1] == :sym && args.empty? && %i[sort min max].include?(name) # symbols order by name
        i.op = :call; i.args = [fn(:"__arr_#{name}_sym"), recv]; return
      end
      if t == :sym && args.size == 1 && %i[<=> start_with? end_with? [] ==].include?(name) && name != :==
        nm = Inst.new(:call, [fn(:__sym_name), recv]); nm.ty = :str; nm.block = i.block; i.block.insts.insert(i.block.insts.index(i), nm)
        a0 = args[0]
        if of(f, a0) == :sym then a0 = Inst.new(:call, [fn(:__sym_name), a0]); a0.ty = :str; a0.block = i.block; i.block.insts.insert(i.block.insts.index(i), a0) end
        i.op = :mcall; i.args = [name, nm, a0]; i.ty = nil; return bind(f, i)
      end
      if t == :float && args.empty? && %i[round floor ceil truncate to_i].include?(name)
        i.op = :call; i.args = [fn(name == :round ? :__float_round0 : name == :floor ? :__num_floor : name == :ceil ? :__num_ceil : :__num_truncate), recv]; i.ty = :int; return
      end
      if t == :float && args.size == 1 && name == :fdiv then i.op = :div; i.args = [recv, args[0]]; i.ty = :float; return end
      if t == :float && args.size == 1 && name == :divmod then i.op = :call; i.args = [fn(:__float_divmod), recv, args[0]]; return end
      if t == :int && args.size == 1 && name == :divmod && of(f, args[0]) == :float then i.op = :call; i.args = [fn(:__float_divmod), recv, args[0]]; return end
      fam = hsh(t) ? "hash" : (t == :int || t == :float || t == :int?) ? "num" : t == :str ? "str" : big?(t) ? "big" : arr(t) ? "arr" : t == :sym ? "sym" : t == :nil ? "nil" : t == :bool ? "bool" : nil
      if fam && %w[sym nil bool big].include?(fam) && !prelude_method(fam, name, args.size) && prelude_method("obj", name, args.size) then fam = "obj" end # a `class Object` def reached through a Symbol/nil/bool/Bignum
      if fam == "arr" && %i[flatten join].include?(name) && arr(t[1]) && t[1][1] != :dyn && (name == :flatten ? args.empty? : args.size <= 1) && @settled && !(recv.is_a?(Inst) && mixed_literal?(recv)) # a typed nested array: flatten the typed levels first (the prelude's flatten/join see tagged elements)
        inner = recv; it = t
        while arr(it) && arr(it[1]) && it[1][1] != :dyn
          c = Inst.new(:call, [fn(:__arr_flat1_typed), inner]); c.ty = nil; c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c)
          inner = c; it = it[1]
        end
        i.args[1] = inner; return
      end
      if fam == "hash" && !prelude_method("hash", name, args.size) && HASH_VIA_PAIRS.include?(name) && prelude_method("arr", name, args.size) # an Enumerable method a Hash answers through its pairs
        pairs = Inst.new(:call, [fn(:__hash_to_a), recv]); pairs.ty = nil; pairs.block = i.block; i.block.insts.insert(i.block.insts.index(i), pairs)
        i.args[1] = pairs; return
      end
      if fam && (fn = prelude_method(fam, name, args.size))
        if fam == "str" && args.any? { |a| a.op == :const && a.ty == :nil } # "s".index(nil): TypeError, not a null read
          w = Inst.new(:sconst, ["String"]); w.ty = :str; w.block = i.block; i.block.insts.insert(i.block.insts.index(i), w)
          i.op = :call; i.args = [fn(:__raise_no_conversion), w]; i.ty = :int?; return
        end
        i.op = :call; i.args = [fn, recv, *args, *default_args(fn, i, args.size)]; i.routed = name; return # routed by the receiver's family: rebindable if the receiver changes kind
      end
      if t == :int && %i[succ pred].include?(name) && args.empty? # Integer#succ / #pred
        c = Inst.new(:const, [1]); c.ty = :int; c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c)
        i.op = name == :succ ? :add : :sub; i.args = [recv, c]; return
      end
      # prelude methods take no optional parameters: an arity-suffixed name (__str_rjust1) serves the shorter call
      if arr(t) && name == :to_a && args.empty?
        return unless @settled && !provisional?(f, recv)
        assume_type(f, i, recv)
        i.op = :nop; i.args = [recv]; i.identity_nop = true; i.ty = t; return
      end
      return unless t.is_a?(Symbol) && (klass = @classes[t])
      # a class without the method but one NilClass has (to_a, to_s, inspect, nil?, to_i ...): the slot can be nil (a
      # method returning the object or nil) -- nil's answer when the word is 0, else the class's method (or NoMethodError)
      # a class without the method while the receiver's set may still widen (an element of a mixed array
      # seen one class at a time): wait; settled, it is Ruby's NoMethodError at run time (a trap)
      unless klass.find_reader(name) && args.empty? || klass.find_writer(name) && args.size == 1 || klass.find_method(name) || klass.find_method(:method_missing)
        if @lower.object_def_names&.include?(name) && (of_ = prelude_method("obj", name, args.size)) # a `class Object` def on an object of a class that did not take it (a closure, a library class): the obj family, boxed
          bx = Inst.new(:box, [recv, t]); bx.ty = :dyn; bx.block = i.block; i.block.insts.insert(i.block.insts.index(i), bx)
          related(klass).each { _1.tagged = true; _1.boxed = true }
          i.op = :call; i.args = [of_, bx, *args]; i.ty = nil; of_.ptypes[0] = :dyn; return
        end
        return unless @settled
        no_method_error(i, "undefined method '#{name}' for an instance of #{klass.name}"); return
      end
      kind, payload = resolve(klass, name, args.size, allow_missing: true)
      if kind == :call && klass.closure && name == :call && args.size != payload.params.size - 1 # proc arity: missing args are nil, extras dropped (or gathered by *rest)
        want = payload.params.size - 1
        if args.size == 1 && want > 1 && !payload.strict_arity && (at = of(f, args[0])) && arr(at) # one Array argument auto-splats across the parameters (proc semantics)
          return unless at[1] # wait for the element type
          a = args[0]
          args = (0...want).map do |k|
            kc = Inst.new(:const, [k]); kc.ty = :int; kc.block = i.block; i.block.insts.insert(i.block.insts.index(i), kc)
            g = Inst.new(:idx, [a, kc]); g.block = i.block; g.destructure = true; i.block.insts.insert(i.block.insts.index(i), g); g
          end
          i.args = [name, recv, *args]; # fall through to the call with the pieces
        end
        if payload.rest # the last parameter takes the extras as an array
          fixed = want - 1
          extras = args[fixed..] || []
          if payload.strict_arity && args.size < fixed then arity_error(f, i, args.size, "#{fixed}+"); return end # Ruby's ArgumentError, at run time
          while extras.size < 0 do end
          pack = pack_insts(i, extras); args = (args[0, fixed] + Array.new([fixed - args.size, 0].max) { c = Inst.new(:const, [0]); c.ty = :nil; c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c); c } + [pack])
        else
          if payload.strict_arity then arity_error(f, i, args.size, want.to_s); return end # Ruby's ArgumentError, at run time
          args = args[0, want]
          while args.size < want
            c = Inst.new(:const, [0]); c.ty = :nil; c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c); args << c
          end
        end
      end
      case kind
      when :fld_get then i.op = :fld_get; i.args = [recv, payload]
      when :fld_set then i.op = :fld_set; i.args = [recv, payload, args[0]]
      when :call
        missing = payload.params.size - 1 - args.size
        if !payload.rest && missing > 0
          defaults = @lower.optional_defaults(payload)
          unless missing <= defaults.size && defaults.last(missing).none? { _1 == :unsupported }
            raise "#{payload.name}: missing arguments or unsupported method defaults"
          end
          args += default_args(payload, i, args.size)
        end
        i.op = :call; i.args = [payload, recv, *args]
      when :missing # method_missing(name, *args): the name is a compile-time symbol, args packed
        i.op = :call; i.args = [payload, recv, sym_const(i, name), pack_args(i, args)]
      end
    end

    # the arity-suffixed helper first; the plain name only if it takes receiver + argc parameters
    # (falling back regardless of arity silently dropped arguments: [1, 2, 2].count(2) was 3)
    def self.prelude_method(fam, name, argc)
      return fn(:__source_str_encoding) if fam == "str" && name == :encoding && argc == 0 && @lower&.native_registry&.source_values?
      base = name.to_s.sub("?", "_p").sub("!", "_bang")
      f = fnq(:"__#{fam}_#{base}#{argc}")
      return f if f
      f = fnq(:"__#{fam}_#{base}") or return nil
      return f if f.rest || f.params.size == argc + 1
      # fewer arguments than parameters: fine when the missing ones are optionals with literal defaults
      @lower.required_count(f) <= argc + 1 && argc + 1 <= f.params.size && @lower.optional_defaults(f).none? { _1 == :unsupported } ? f : nil
    end

    # the constants that complete a routed call to a prelude function with optional parameters
    def self.default_args(f, at, argc)
      missing = f.params.size - (argc + 1)
      return [] if missing <= 0
      @lower.optional_defaults(f).last(missing).map do |v|
        c = Inst.new(:const, [v || 0]); c.ty = v.nil? ? :nil : :int; c.block = at.block
        at.block.insts.insert(at.block.insts.index(at), c); c
      end
    end

    # the values as a fresh array, built before `at`
    def self.pack_insts(at, vals)
      b = at.block; ix = at.block.insts.index(at)
      n = Inst.new(:const, [vals.size]); n.ty = :int; n.block = b
      z = Inst.new(:const, [0]); z.ty = :nil; z.block = b
      arr = Inst.new(:anew, [n, z]); arr.block = b
      b.insts.insert(ix, n, z, arr); ix += 3
      vals.each_with_index do |v, k|
        kc = Inst.new(:const, [k]); kc.ty = :int; kc.block = b
        arr = Inst.new(:aset, [arr, kc, v]).tap { _1.block = b }
        b.insts.insert(ix, kc, arr); ix += 2
      end
      arr
    end

    def self.sym_const(at, name)
      c = Inst.new(:const, [@lower.sym_id(name)]); c.ty = :sym; c.block = at.block
      at.block.insts.insert(at.block.insts.index(at), c); c
    end

    # *args as a fresh array built just before the call
    def self.pack_args(at, args)
      ins = ->(op, a, ty) { x = Inst.new(op, a); x.ty = ty; x.block = at.block; at.block.insts.insert(at.block.insts.index(at), x); x }
      n = ins.(:const, [args.size], :int)
      nilc = ins.(:const, [0], :nil)
      arr = ins.(:anew, [n, nilc], [:arr, nil])
      args.each_with_index { |a, k| arr = ins.(:aset, [arr, ins.(:const, [k], :int), a], nil) }
      arr
    end

    # send with a computed symbol: one arm per method of the class (and attrs)
    # whose arity matches; dispatch compares symbol ids
    def self.dsend(f, i)
      name_v, recv, *args = i.args
      if of(f, name_v) == :str # a String name: its symbol
        c = Inst.new(:call, [fn(:__str_to_sym), name_v]); c.ty = :sym; c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c)
        i.args[0] = name_v = c
      end
      t = of(f, recv)
      return unless t.is_a?(Symbol) && (klass = @classes[t])
      arms = []
      each_method(klass) do |mname, kind, payload, arity|
        next unless arity == args.size
        next if klass.native_origin && @lower&.native_registry&.inline_sealed_helper?(klass.native_origin, mname)
        arms << [@lower.sym_id(mname), kind, payload]
      end
      i.op = :sendsw; i.args = [arms, name_v, recv, *args]
    end

    def self.each_method(klass, &b)
      seen = {}
      k = klass
      while k
        k.readers.each { |n, iv| next if seen[n]; seen[n] = true; b.(n, :fld_get, klass.ivar(iv), 0) }
        k.writers.each { |n, iv| next if seen[n]; seen[n] = true; b.(n, :fld_set, klass.ivar(iv), 1) }
        k.methods.each { |n, m| next if seen[n] || n == :initialize || n == :method_missing; seen[n] = true; b.(n, :call, m, m.params.size - 1) }
        k = k.superclass
      end
    end

    # ssub is one local binding of idx, not a permanent choice across discovery.
    # The synthetic length for s[k] is removed; s[k, length] keeps its operands.
    def self.reopen_string_index(f, i)
      return false unless i.op == :ssub && i.assumed&.last == :str
      type = of(f, i.args[0])
      return false unless type && type != :str
      i.args = i.args.first(2) if i.single
      i.op = :idx; i.ty = nil; i.assumed = nil; i.single = nil
      true
    end

    # [] / []= once the receiver's type is known
    def self.index(f, i)
      r = i.args[0]
      t = of(f, r)
      t ||= { hnew: [:hash, nil, nil], anew: [:arr, nil] }[r.op] if r.is_a?(Inst) # empty literal, nothing stored yet
      return unless t
      # a container whose elements are still unknown may yet turn out to be something else entirely
      # (a tagged value, a string): wait, unless it is our own fresh literal
      return if partial?(t) && !@settled && !(r.is_a?(Inst) && (literal_origin?(r)))
      # an element read out of a container still being typed (x[6][0]): its type may widen to dyn; the by-type rewrite waits
      # an element read whose container holds several kinds (x[6][0] on a mixed literal): the element is tagged, decided at run time
      if r.is_a?(Inst) && %i[aget hget hval_at apop].include?(r.op) && (ct = of(f, r.args[0])) && ((arr(ct) && ct[1] == :dyn) || (hsh(ct) && ct[2] == :dyn)) && t != :dyn
        return # the element's own type is provisional; the container says dyn -- the dyn path takes it once the read is typed dyn
      end
      if !@settled && r.is_a?(Inst) && %i[aget hget hval_at apop].include?(r.op) && r.args[0].is_a?(Inst) && mixed_literal?(r.args[0]) && (arr(t) || hsh(t) || t == :str)
        return # an element of a literal that stores several kinds ([1, {a: 1}, [1]]): the element will be tagged; wait for the container to say so
      end
      if arr(t) && i.op == :idx && i.args.size == 3 then i.op = :call; i.args = [fn(:__arr_slice), *i.args]; i.ty = nil # a[start, len]
      elsif arr(t) then i.op = i.op == :idx ? :aget : :aset; i.assumed = [r, :arr]
      elsif hsh(t) then i.op = i.op == :idx ? :hget : :hset; i.assumed = [r, :hash]
      elsif t == :str && !@lower&.prelude_function?(f) && provisional?(f, r) then nil # parameters, fields and call results may still turn tagged: wait
      elsif t == :str && i.op == :idx_set then i.op = :call; i.args = [fn(:__str_set_at), *i.args]; i.ty = :str # s[i] = "c"
      elsif t == :str && i.op == :idx then i.assumed = [r, :str]; i.op = :ssub; i.single = (i.args.size == 2); i.args << (c = Inst.new(:const, [1]); c.ty = :int; c.block = i.block; i.block.insts.insert(i.block.insts.index(i), c); c) if i.args.size == 2
      elsif classes_of(t) # an object: its own [] / []= method
        i.args = [i.op == :idx ? :[] : :[]=, *i.args]; i.op = :mcall; i.ty = nil; bind(f, i)
      elsif t == :nil && @settled # indexing nil: dead code behind a nil? guard, or a NoMethodError at run time: trap, and the value is a constant
        i.nil_index = [i.op, i.args.dup]
        assume_type(f, i, r)
        no_method_error(i, "undefined method '[]' for nil")
      elsif t == :nil then nil
      elsif @settled && %i[int int? float bool].include?(t) && i.op == :idx && i.args.size == 2 && i.args[1].op == :const && i.destructure
        # a block |x, y| over scalar elements: x takes the element, y is nil (Ruby's one-value destructuring)
        return if provisional?(f, r)
        assume_type(f, i, r)
        if i.args[1].args[0] == 0 then i.op = :nop; i.args = [r]; i.ty = t
        else i.op = :const; i.args = [0]; i.ty = :nil end
      elsif t == :int && i.args.size == 2 && @settled && !provisional?(f, r) && of(f, i.args[1]) == :int && !provisional?(f, i.args[1]) # n[k]: bit k
        assume_type(f, i, r)
        one = Inst.new(:const, [1]); one.ty = :int; one.block = i.block; i.block.insts.insert(i.block.insts.index(i), one)
        sh = Inst.new(:shr, [r, i.args[1]]); sh.ty = :int; sh.block = i.block; i.block.insts.insert(i.block.insts.index(i), sh)
        assume_type(f, sh, i.args[1])
        i.op = :and; i.args = [sh, one]; i.ty = :int
      elsif t == :sym && @settled && !provisional?(f, r) # :abc[0]: index the name
        nm = Inst.new(:call, [fn(:__sym_name), r]); nm.ty = :str; nm.block = i.block; i.block.insts.insert(i.block.insts.index(i), nm)
        assume_type(f, nm, r)
        i.args[0] = nm; i.ty = nil
      elsif %i[int sym].include?(t) && (!@settled || provisional?(f, r) || (t == :int && i.args.size == 2 && provisional?(f, i.args[1]))) then nil
      elsif @settled then raise "[] on #{t.inspect}" end # a scalar before settling may be a provisional join: wait
    end

    # a class with its ancestors and descendants: one layout
    # the type of self inside klass's methods: the class alone, or with every descendant (an inherited
    # method runs on subclass instances too; a call on self then dispatches on the real class)
    def self.self_type(klass)
      return klass.name if klass.closure
      descendants = @classes.values.select { |c| c != klass && !c.closure && ancestor?(c, klass.name) && !c.mixins&.include?(klass.name) }
      descendants.empty? ? klass.name : [:poly, [klass.name, *descendants.map(&:name)]]
    end

    def self.related(klass)
      ups = []; c = klass.superclass; (ups << c; c = c.superclass) while c
      [klass, *ups, *@classes.values.select { |c| ancestor?(c, klass.name) && c != klass }]
    end

    def self.ancestor?(klass, cname) # a superclass, or a module mixed into one
      k = klass
      while k
        return true if k.name == cname || k.mixins&.include?(cname)
        k = k.superclass
      end
      false
    end

    def self.resolve(klass, name, nargs, allow_missing: false, trap_missing: false)
      # the nearest definition up the chain wins, whether a def or an attr_*: a subclass's `def s` overrides an inherited reader
      k = klass
      while k
        if k.methods[name] then return [:call, k.methods[name]] end
        if (iv = k.readers[name]) && nargs == 0 then return [:fld_get, klass.ivar(iv)] end
        if (iv = k.writers[name]) && nargs == 1 then return [:fld_set, klass.ivar(iv)] end
        k = k.superclass
      end
      if (iv = klass.find_reader(name)) && nargs == 0 then [:fld_get, klass.ivar(iv)]
      elsif (iv = klass.find_writer(name)) && nargs == 1 then [:fld_set, klass.ivar(iv)]
      elsif (m = klass.find_method(name)) then [:call, m]
      elsif allow_missing && (mm = klass.find_method(:method_missing)) then [:missing, mm]
      elsif trap_missing then [:trap, nil] # Ruby's NoMethodError, if this arm ever runs
      else raise "no method #{name} on #{klass.name}"
      end
    end

    def self.sw_arm_type(f, i, kind, payload)
      case kind
      when :fld_get then @ivars[of(f, i.args[2])][payload]
      when :fld_set then of(f, i.args[3])
      when :call then payload.rtype
      end
    end

    # what a pcall arm answers
    def self.arm_type(f, i, arm)
      klass, kind, payload = arm
      case kind
      when :fld_get then ivar_type(klass.name, payload) # the field may be set by a superclass's initialize
      when :fld_set then of(f, i.args[2])
      when :call then payload.rtype
      when :identity then :bool
      end
    end

    def self.infer(f, i)
      a = i.args
      case i.op
      when :const then %i[nil sym bool lambda str].include?(i.ty) ? i.ty : :int # :str: the nil word in a String slot (__nil_str_value)
      when :fconst then :float
      when :sconst, :scat, :sappend, :itos, :bool_to_s, :chr, :sdup, :salloc then :str
      when :rawld8 then :int
      when :mkbuf, :bufappend then :strbuf
      when :bufderef then :str
      when :apop then (t = of(f, a[0])) && arr(t) ? t[1] : nil
      when :nop then i.identity_nop ? of(f, a[0]) : (partial?(i.ty) ? of(f, a[0]) || i.ty : i.ty || of(f, a[0])) # identity nops follow source widening; narrowing/reinterpretation nops keep their hint
      when :is_sym, :is_dyn, :is_arr then :bool
      when :hcap, :gcepoch, :hsave, :sys then :int
      when :cell_new then (t = of(f, a[0])) && [:cell, t]
      when :cell_get then (t = of(f, a[0])) && t.is_a?(Array) && t[0] == :cell ? t[1] : nil
      when :cell_set then :int
      when :try_push, :try_pop, :raise, :class_id, :zcheck then :int
      when :exc_value then @exc_type || (fn(:__raise_zero_div); :StandardError) # nothing in the program raises yet: the runtime still can (ZeroDivisionError; demanding its raiser types the message)
      when :hkey_at then (t = of(f, a[0])) && hsh(t) ? t[1] : nil
      when :hval_at then (t = of(f, a[0])) && hsh(t) ? t[2] : nil
      when :seq, :sne, :scmp then :bool
      when :puts_i, :puts_str, :puts_bool, :puts_opt, :p_opt, :puts_nil, :print_i, :print_str, :p_str then :int
      when :p_v, :print_v then of(f, a[0]) && :int
      when :inspect_v then of(f, a[0]) && :str
      when :idx, :idx_set, :dsend, :mcall then nil
      when :lshift_or_append then (t = of(f, a[0])) && (t == :int ? :int : t)
      when :to_s then (t = of(f, a[0])) && (t == :str ? :str : narrow(t) == :int ? :str : %i[nil bool float int?].include?(t) ? :str : nil)
      when :puts_v then of(f, a[0]) && :int
      when :add, :sub, :mul, :div
        l, r = of(f, a[0]), of(f, a[1])
        return nil if classes_of(l) # an object's operator: the method call the rewrite makes decides (joining would say dyn)
        l && r ? join(narrow(l), narrow(r)) : nil # both sides known, or no guess: a str * n is not an int
      when :and, :or then (lt = of(f, a[0]); rt = of(f, a[1]); [lt, rt].all? { %i[bool nil].include?(_1) } || (%i[bool nil].include?(lt) && a[1].is_a?(Inst) && a[1].truthed) ? :bool : :int) # nil is the word 0, false: nil & x, nil | x are booleans
      when :xor then [of(f, a[0]), of(f, a[1])].all? { %i[bool nil].include?(_1) } ? :bool : :int
      when :mod then i.args.any? { of(f, _1) == :float } ? :float : :int
      when :fld_get_i then :dyn
      when :fld_set_i then of(f, a[2])
      when :sascii then :bool
      when :sclen then :int
      when :native_call then :int
      when :source_guard then :nil
      when :context_switch_value then :dyn
      when :shl, :shr, :to_i, :alen, :ipow, :rawld, :rawld32, :gbase, :adrlbl, :rawst, :rawmmap, :rawmunmap, :gc_native_call, :context_switch, :context_capture, :trap, :fbits, :lsr, :clz, :umulh, :wmul, :wadd, :wsub, :handle then :int
      when :cmp, :ucmp, :isa, :isa_dyn then :bool
      when :box then :dyn
      when :unbox then a[1]
      when :dyn_tag then :int
      when :pcall then a[0].map { arm_type(f, i, _1) }.reduce(nil) { join(_1, _2) }
      when :sendsw then a[0].map { |(_, kind, payload)| sw_arm_type(f, i, kind, payload) }.reduce(nil) { join(_1, _2) }
      when :dsend then nil
      when :gc_now, :raise_any, :setslot, :retag then :int
      when :respond_to_q then :bool
      when :str_or_empty then :str
      when :to_f, :fsqrt, :libm, :clock then :float
      when :eputs_v, :eputs_str then :int
      when :pow then (l = of(f, a[0])) && (r = of(f, a[1])) ? (join(narrow(l), narrow(r)) == :float ? :float : :int) : nil # both sides known first
      when :seq_char then :bool
      when :anew then (t = of(f, a[1])) && t != :nil ? [:arr, t] : [:arr, nil] # partial until a store
      when :hnew then [:hash, nil, nil]
      when :hget then (t = of(f, a[0])) && hsh(t) ? nullable(t[2]) : nil
      when :hset, :hset_raw then of(f, a[0])
      when :hkey then :bool
      when :hkeys then (t = of(f, a[0])) && hsh(t) ? [:arr, t[1]] : nil
      when :ssub then :str
      when :aget then (t = of(f, a[0])) && arr(t) ? nullable(t[1]) : nil
      when :aset then of(f, a[0])
      when :phi
        # an Integer meeting a Float at a branch merge keeps its identity (cond ? 1 : 2.0 prints 1, not 1.0);
        # at a loop header it becomes a Float (x = 0; loop { x += 0.5 }): the arithmetic is the same and
        # the loop stays untagged
        header = i.block.name.to_s.start_with?("head", "retry")
        a.map { of(f, _2) }.reduce(nil) do |left, right|
          # Big helpers merge a freshly allocated limb Array with a Big result.
          # This is private storage, not a Ruby Integer beside a Ruby Array.
          limbs = @lower&.big_limb_function?(f) &&
            ((big?(left) && arr(right) && [nil, :int, :int?].include?(right[1])) ||
             (big?(right) && arr(left) && [nil, :int, :int?].include?(left[1])))
          header || limbs ? join(left, right) : join_elem(left, right)
        end
      when :call
        # a generic prelude function may still be swapped for an instance once the argument
        # types are known: commit to no result type before then
        rt = generic?(a[0]) && (a[1..].any? { |v| of(f, v).nil? } || deferred_generic?(a[0], a[1..].map { of(f, _1) })) ? nil : a[0].rtype
        rt = BIG if rt && arr(rt) && %i[int int?].include?(rt[1]) && a[0].name.to_s.start_with?("__big_") && !BIG_INTARR_RESULTS.include?(a[0].name) # the Bignum library's arrays are Bignums
        rt
      when :todyn then :dyn
      when :itof, :ffrom then :float
      when :onew then (subs = @classes.values.select { |c| c.superclass.equal?(a[0]) && c.name.to_s.include?("$") }).empty? ? a[0].name : [:poly, [a[0].name, *subs.map(&:name)].sort] # an object that may be retagged to a hidden subclass (def x.m): the set
      when :fld_get then (k = of(f, a[0])) && ivar_type(k, a[1])
      when :fld_set then of(f, a[2])
      when :gget then @consts[a[0]]
      when :gset then of(f, a[1])
      end
    end

    # an ivar's type: joined over the class and its subclasses (same offset)
    def self.ivar_type(k, ix)
      # a poly receiver (an inherited field read on a set of related classes): the field has
      # the same index in every member, so join their types
      return k[1].map { ivar_type(_1, ix) }.reduce(nil) { join(_1, _2) } if poly?(k)
      klass = @classes[k] or raise "ivar_type: receiver typed #{k.inspect}"
      # the slot's type is whatever any class sharing the slot stores there: this class, the
      # ancestors whose initialize may set it, and the descendants that inherit it
      ups = []; c = klass.superclass; (ups << c; c = c.superclass) while c
      downs = @classes.values.select { |c| ancestor?(c, klass.name) && c != klass }
      [klass, *ups, *downs].map { @ivars[_1.name][ix] }.reduce(nil) { join(_1, _2) }
    end

    # insert itof where an int flows into a float position, and box where a
    # typed value flows into a :dyn position
    # Representation changes where a value meets a slot of a wider type: int -> float
    # (itof), typed -> :dyn (box), int -> Bignum (__big_from_int). One walk over every
    # slot position; each coercion is a rule from (value type, slot type) to an instruction.
    def self.convert(f)
      f.blocks.each do |b|
        b.insts.dup.each do |i|
          # operators: a float or Bignum operand lifts the other
          case i.op
          when :add, :sub, :mul, :div, :cmp, :mod
            if i.args.any? { of(f, _1) == :float }
              i.args.map! { |v| %i[int int?].include?(of(f, v)) ? coerce(f, b, i, v, :float) : v }
              i.cond = :"f#{i.cond}" if i.op == :cmp && !i.cond.to_s.start_with?("f") # idempotent: a function may be typed twice (the resident compiler)
            end
          when :fsqrt then i.args[0] = coerce(f, b, i, i.args[0], :float)
          when :libm then i.args[1..].each_with_index { |v, k| i.args[k + 1] = coerce(f, b, i, v, :float) }
          when :pow
            if i.ty == :float then i.args.map! { |v| coerce(f, b, i, v, :float) }; i.op = :fpow
            else i.op = :ipow end
          end
          each_slot(f, i) { |v, dest, set| set.(coerce(f, b, i, v, dest)) }
        end
        b.phis.each do |p|
          p.args.map! { |(pred, v)| [pred, coerce(f, pred, pred.term, v, p.ty)] }
        end
      end
    end

    # is this phi read by nothing but a ret? (cached per function per round: the scan is O(insts))
    def self.phi_only_returned?(f, ph)
      @phi_users_cache ||= {}
      key = f.object_id
      entry = @phi_users_cache[key]
      unless entry
        users = Hash.new { |h, k| h[k] = [] }
        f.all.each { |u| (u.op == :phi ? u.args.map(&:last) : u.args).each { |a| users[a] << u if a.is_a?(Inst) && a.op == :phi } }
        entry = @phi_users_cache[key] = users
      end
      entry[ph].all? { |u| u.op == :ret }
    end

    # like each_flow, with a setter for the operand position
    def self.each_slot(f, i)
      case i.op
      when :aset
        t = of(f, i.args[0]); yield i.args[2], t[1], ->(w) { i.args[2] = w } if arr(t)
      when :hset, :hset_raw
        t = of(f, i.args[0])
        if hsh(t) then yield i.args[1], t[1], ->(w) { i.args[1] = w }; yield i.args[2], t[2], ->(w) { i.args[2] = w } end
      when :hget, :hkey # a lookup key takes the hash's key representation too
        t = of(f, i.args[0]); yield i.args[1], t[1], ->(w) { i.args[1] = w } if hsh(t)
      when :fld_set
        # An untyped receiver has no slot representation yet (as in each_flow).
        # Do not invent one for an unused body or a non-returning call's result.
        t = of(f, i.args[0])
        yield i.args[2], ivar_type(t, i.args[1]), ->(w) { i.args[2] = w } if t
      when :fld_set_i then yield i.args[2], :dyn, ->(w) { i.args[2] = w } # a reflective class: every field is dyn
      when :cell_set then (t = of(f, i.args[0])) && cell?(t) && (yield i.args[1], t[1], ->(w) { i.args[1] = w })
      when :gset then yield i.args[1], @consts[i.args[0]], ->(w) { i.args[1] = w }
      when :call then i.args[1..].each_with_index { |v, k| yield v, i.args[0].ptypes[k], ->(w) { i.args[k + 1] = w } }
      when :ret then yield i.args[0], f.rtype, ->(w) { i.args[0] = w }
      end
    end

    # `1.5 + "s"`: a TypeError at run time, with Ruby's wording (a provisional nil join is left alone: only a literal nil)
    # 5 + obj where obj's class defines coerce: a, b = obj.coerce(5); a op b (Ruby's numeric protocol)
    def self.numeric_coerce(f, i)
      l, r = i.args
      lt, rt = of(f, l), of(f, r)
      if %i[int int? float].include?(lt) && (cs = classes_of(rt)) && cs.all? { @classes[_1].find_method(:coerce) }
        b = i.block; at = b.insts.index(i)
        pair = Inst.new(:mcall, [:coerce, r, l]); pair.block = b; b.insts.insert(at, pair); bind(f, pair)
        z = Inst.new(:const, [0]); z.ty = :int; z.block = b; b.insts.insert(at + 1, z)
        o = Inst.new(:const, [1]); o.ty = :int; o.block = b; b.insts.insert(at + 2, o)
        a0 = Inst.new(:idx, [pair, z]); a0.block = b; b.insts.insert(at + 3, a0)
        a1 = Inst.new(:idx, [pair, o]); a1.block = b; b.insts.insert(at + 4, a1)
        i.args = [a0, a1]; i.ty = nil
        return true
      end
      false
    end

    def self.coerce_error(f, i)
      l, r = i.args
      lt, rt = of(f, l), of(f, r)
      return false unless %i[int int? float].include?(lt) && rt && (!%i[int int? float dyn nil].include?(rt) || rt == :nil && r.op == :const)
      what = rt == :str ? "String" : rt == :sym ? (r.op == :const ? ":" + @lower.syms.key(r.args[0]).to_s : "Symbol") : rt == :bool ? "true" : rt == :nil ? "nil" : arr(rt) ? "Array" : hsh(rt) ? "Hash" : rt.to_s
      into = lt == :float ? "Float" : "Integer"
      w = Inst.new(:sconst, [what]); w.ty = :str; w.block = i.block; i.block.insts.insert(i.block.insts.index(i), w)
      n = Inst.new(:sconst, [into]); n.ty = :str; n.block = i.block; i.block.insts.insert(i.block.insts.index(i), n)
      i.op = :call; i.args = [fn(:__raise_coerce), w, n]; i.ty = lt
      true
    end

    def self.drop_dead_phis(f)
      loop do
        used = Passes.phi_liveness(f.all)
        dead = f.blocks.flat_map { |b| b.phis.select { |p| !used[p] } }
        break if dead.empty?
        f.blocks.each { |b| b.phis.reject! { |p| dead.include?(p) } }
      end
    end

    # the Ruby method a prelude family function implements: __arr_sort_by$1 -> :sort_by, __str_to_i1 -> :to_i, __num_even_p -> :even?
    def self.method_name_of(callee)
      base = callee.name.to_s.sub(/\$.*\z/, "").sub(/\A__(str|arr|hash|num)_/, "")
      base = base.sub(/\d+\z/, "") # arity suffix
      base = base.sub(/_p\z/, "?").sub(/_bang\z/, "!")
      return nil if base.empty? || base.include?("_") && !%i[each_with_index each_slice each_cons sort_by group_by min_by max_by each_with_object find_index take_while drop_while flat_map filter_map start_with? end_with? to_s to_i to_f to_a to_h to_sym each_char each_line each_byte].include?(base.to_sym) && !Lower::ENUMERABLE.include?(base.to_sym)
      base.to_sym
    end

    def self.unbox_fn(dest)
      case dest
      when :int, :int? then :__dyn_int
      when :str then :__dyn_str
      when :sym then :__dyn_sym
      when :float then :__dyn_float
      else big?(dest) ? :__dyn_to_big : arr(dest) ? :__dyn_arr : hsh(dest) ? :__dyn_hash : nil
      end
    end

    # the value v as the slot type dest, or v itself when no change of representation is needed
    def self.coerce(f, blk, before, v, dest)
      t = of(f, v)
      return v if t.nil? || dest.nil? || t == dest
      c = case
          when dest == :int? && t == :nil then Inst.new(:const, [INT_NIL]).tap { _1.ty = :int } # nil into a nullable-int slot: the sentinel
          when dest == :float && (t == :int || t == :int?) then Inst.new(:itof, [v]).tap { _1.ty = :float } # a nil here would have raised already
          when dest == :dyn && t != :dyn then Inst.new(:box, [v, t]).tap { _1.ty = :dyn }
          when big?(dest) && t == :dyn then Inst.new(:call, [fn(:__dyn_to_big), v]).tap { _1.ty = BIG } # a Bignum that travelled boxed (an ivar, a container): tag 4 as its limbs, a fixnum lifted
          when t == :dyn && (un = unbox_fn(dest)) then Inst.new(:call, [fn(un), v]).tap { _1.ty = dest } # a tagged value into a typed slot: unbox, trapping on the wrong tag
          when big?(dest) && %i[int int?].include?(t) then Inst.new(:call, [fn(:__big_from_int), v]).tap { _1.ty = BIG }
          when big?(dest) && arr(t) && t[1] == :dyn && v.op == :call && v.args[0].name == :__dyn_arr then Inst.new(:call, [fn(:__dyn_to_big), v.args[1]]).tap { _1.ty = BIG } # the same, already half-unboxed
          else return v
          end
      c.block = blk
      blk.insts.insert(blk.insts.index(before), c)
      c
    end
  end
end
