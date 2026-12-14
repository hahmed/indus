# SSA IR: values, blocks, functions.
module Indus
  class Inst
    attr_accessor :load_refusal # runtime loading: refuse only if the instruction survives reachability
    attr_accessor :super_call # static super dispatch: must never be re-virtualized on a poly receiver
    attr_accessor :native_allocated # construction passed the registered native allocation stage
    attr_accessor :value_initialization # private canonical-value field initialization only
    attr_accessor :permanent_root # settled expected value type on a permanent root store
    attr_accessor :class_origin # constant AST for a statically known class/module value; never inferred from a String
    attr_accessor :bound_to # the generic instance a call last took its result type from
    attr_accessor :assumed # [operand, type] an irreversible by-type rewrite relied on; checked after typing
    attr_accessor :guard_narrowing # original unbox operands for a provisional incompatible-guard refusal
    attr_accessor :nil_index # original indexing operation while its receiver is provisionally nil
    attr_accessor :hoisted # a const moved to a loop preheader: lives in a register across the loop
    attr_accessor :kind, :ngrown # aslot: type of the kept value; hrestore: how many grown handles precede the slots
    attr_accessor :routed # the method name a call was routed from by the receiver's builtin family
    attr_accessor :nocheck # an add/sub/mul whose range analysis proves it cannot overflow
    attr_accessor :nonneg # a div/mod whose operands are provably non-negative: no floor fix-up
    attr_accessor :op, :args, :block, :reg, :cond, :slot, :shared, :ty, :stack, :home, :uses
    attr_accessor :strict # to_i from Kernel#Integer: junk raises
    attr_accessor :single # ssub from s[i] (one index): nil past the end
    attr_accessor :truthed # a truthiness test inserted for a boolean operator (not to be wrapped again)
    attr_accessor :keyed_by_name # symbol sort keys already converted to their names
    attr_accessor :splice_vals # an __arr_splice call whose replacement argument may still be a scalar
    attr_accessor :raw_shift # a shift the helper itself performs (count already checked)
    attr_accessor :key_copied # an hset whose String key was copied (Ruby's dup-freeze of string keys)
    attr_accessor :destructure # an idx that binds a block parameter from an element: a scalar element destructures to [el, nil, ...]
    attr_accessor :dyn_split # the builtin arm of a tag branch (Types.split_dyn_object): not split again
    attr_accessor :method_registration # validated non-allocating source method binding store
    attr_accessor :allocator_registration # validated non-allocating source callback binding store
    attr_accessor :identity_cmp # Object's super == compares object identity, never a user == override
    attr_accessor :identity_nop # a :nop that is a pure receiver identity (freeze/itself/scalar dup/Array#to_a), not a narrowing/reinterpretation hint
    attr_reader :id
    @@n = 0
    def initialize(op, args = [], cond = nil) = (@op, @args, @cond, @id = op, args, cond, @@n += 1)
    TERM_OPS = { br: true, condbr: true, ret: true }.freeze
    CALL_OPS = %i[native_call gc_native_call zcheck call mcall sascii sclen trap pcall dsend sendsw puts_i puts_s puts_str eputs_str clock sys try_push raise puts_bool puts_opt p_opt puts_nil puts_nil_word p_str print_i print_str putc anew aset onew ipow seam sconst scat sjoin sappend seq sne scmp itos stoi bool_to_s chr box sdup salloc cell_new mkbuf bufappend libm fpow hnew hget hset hkey hkeys ssub rawmmap rawmunmap gc_now context_switch context_switch_value].to_h { [_1, true] }.freeze
    def term? = TERM_OPS[op] || false
    def call? = CALL_OPS[op] || (op == :hrestore && args.size > 2 + (ngrown || 0)) # a restore with kept values calls rt_keep_*
    def float? = ty == :float
    def to_s = "v#{id}"
  end

  class Block
    attr_accessor :name, :phis, :insts, :cold
    def initialize(name) = (@name, @phis, @insts = name, [], [])
    def term = (t = insts.last; t if t&.term?)
    def <<(i) = (i.block = self; insts << i; i)
    def phi = (p = Inst.new(:phi, []); p.block = self; phis << p; p)
    def succs
      edges = case term&.op
              when :br then [term.args[0]]
              when :condbr then term.args[1..2]
              else []
              end
      # a handler block is entered by rt_raise, not by a branch: an edge for reachability
      # and layout; the handler's locals come from the try's entry state (lowering), not phis
      edges + insts.select { _1.op == :try_push }.map { _1.args[0] }
    end
  end

  # a user class: ivar layout (8 bytes each, no header), methods, attrs
  class Klass
    attr_reader :name, :ivars, :methods, :readers, :writers
    attr_accessor :nullable_ivars # ivars written only by ||= / &&= somewhere: nil before the first write
    attr_accessor :dyn_ivars # ivars typed dyn by decree: the spare slots a run-time class_eval may name
    attr_accessor :ie_self # a closure whose self (field 0) is set by instance_eval at the call
    attr_accessor :reflective # ivars reflected on by run-time names: every field dyn, a symbol -> index table at run time
    attr_accessor :removed # methods removed by remove_method / undef_method: not found, even in ancestors (undef)
    attr_accessor :arity_info # a closure's parameter shape: { required:, optional: } (for Proc#arity)
    attr_accessor :method_of # a Method object: [owner class name or nil, method name, arity] -- a closure with introspection
    attr_reader :spare_base, :spare_ivars, :native_words
    attr_accessor :native_origin, :native_allocator, :native_gc_reclaimed
    attr_accessor :immutable, :internal_allocation, :internal_ivars # canonical value traits, not an object header
    attr_accessor :allocation_refusal # canonical class exists, but no proved native payload allocator

    def add_native_words(names)
      names.each do |name|
        raise "duplicate inherited native word #{name}" if @native_words.key?(name)
        @native_words[name] = ivar(:"<native:#{name}>")
      end
    end

    def ruby_ivars = @ivars - @spare_ivars - @native_words.values.map { @ivars[_1] } - (@internal_ivars || [])
    SPARES = 4
    # a run-time class_eval may add ivars: reserve dyn-typed spare slots (zero = nil) that the resident compiler names later
    def reserve_spares
      return if @spare_base
      @spare_base = @ivars.size
      SPARES.times do |i|
        name = :"<spare:#{i}>" # not a Ruby instance-variable name
        ivar(name)
        @spare_ivars << name
        (@dyn_ivars ||= []) << name
      end
    end
    # the resident compiler names a new ivar: it takes the next spare slot
    def claim_spare(name)
      spare = @spare_ivars.shift or raise "#{@name} has no room for a new ivar #{name} (#{SPARES} spare slots per class_eval'd class)"
      ix = @ivars.index(spare)
      @dyn_ivars[@dyn_ivars.index(spare)] = name; @ivars[ix] = name
      ix
    end
    attr_accessor :hidden # method name -> true when private/protected (respond_to? is false; calls still resolve)
    attr_accessor :superclass, :tagged, :boxed, :id, :closure, :mixins, :enumerable, :outer # outer: the class a closure's self belongs to # closure: a lambda literal's anonymous class; mixins: modules included/prepended here
    def initialize(name, superclass = nil)
      @name, @methods, @readers, @writers = name, {}, {}, {}
      @superclass = superclass
      @ivars = superclass ? superclass.ivars.dup : [] # parent's fields first, same offsets
      @native_origin = superclass&.native_origin
      @allocation_refusal = superclass&.allocation_refusal
      @native_allocator = superclass&.native_allocator
      @native_gc_reclaimed = superclass&.native_gc_reclaimed
      @immutable = superclass&.immutable
      @internal_allocation = superclass&.internal_allocation
      @internal_ivars = superclass&.internal_ivars&.dup
      @native_words = superclass ? superclass.native_words.dup : {}
      @spare_ivars = superclass ? superclass.spare_ivars.dup : []
      @spare_base = superclass&.spare_base
      @dyn_ivars = superclass&.dyn_ivars&.dup
    end
    def ivar(n) = (@ivars << n unless @ivars.include?(n); @ivars.index(n))
    def share_ivars(other) # the same arrays: a field named on either shows on both
      @ivars, @spare_ivars, @spare_base, @dyn_ivars = other.ivars, other.spare_ivars, other.spare_base, other.dyn_ivars
      @native_words = other.native_words
    end
    # a class that ever meets another in a poly slot carries its id in word 0
    def base = tagged ? 8 : 0
    def size = @ivars.size * 8 + base
    def find_method(n) = methods[n] || (removed&.[](n) ? nil : superclass&.find_method(n))
    def find_reader(n) = readers[n] || superclass&.find_reader(n)
    def find_writer(n) = writers[n] || superclass&.find_writer(n)
  end

  class Func
    attr_accessor :context_value_entry # internal entry consumes/returns tagged Ruby values
    attr_accessor :strict_arity # a lambda (->(){} / lambda {}): the wrong argument count is an error, not nil-padding
    attr_accessor :unbound_yield # a yield with no block to bind: compiled as a raise; a refusal if the function turns out reachable
    attr_accessor :primary, :versions # a method defined again later: versions behind the primary's slot (see Lower#register_class_body)
    attr_accessor :name, :params, :blocks, :ptypes, :rtype, :cls, :patchable, :leaks, :stores_param, :stores_other, :returns_fresh, :rest, :allocates, :result_unused,
                  :shadowed # the definition this one overrides in the same class's chain (a mixin's, or the one a prepend covers): super's target
    def initialize(name, nparams)
      @name, @params, @blocks = name, Array.new(nparams) { Inst.new(:param) }, [Block.new(:entry)]
    end
    def entry = blocks.first
    def new_block(n) = (b = Block.new(:"#{n}#{blocks.size}"); blocks << b; b)
    def all = blocks.flat_map { |b| b.phis + b.insts }

    def replace_uses(from, to)
      all.each do |i|
        i.op == :phi ? i.args.map! { |(bb, v)| [bb, v == from ? to : v] } : i.args.map! { |a| a == from ? to : a }
        # Dormant executable operands must follow conversions too. Assumed
        # source proofs deliberately retain their original operand identities.
        i.nil_index[1].map! { |a| a == from ? to : a } if i.nil_index
        i.guard_narrowing.map! { |a| a == from ? to : a } if i.guard_narrowing
      end
    end

    # use counts, for decisions like fusing a compare into its branch
    def count_uses!
      all.each { _1.uses = 0 }
      params.each { _1.uses = 0 }
      all.each { |i| (i.op == :phi ? i.args.map(&:last) : i.args).each { _1.uses += 1 if _1.is_a?(Inst) && _1.uses } }
    end

    def dump
      s = "func #{name}(#{params.join(', ')})\n"
      blocks.each do |b|
        s << "#{b.name}:#{b.cold ? ' (cold)' : ''}\n"
        b.phis.each { |p| s << "  #{p} = phi #{p.args.map { |(bb, v)| "[#{bb.name}: #{v}]" }.join(', ')}\n" }
        b.insts.each do |i|
          a = i.args.map do |x|
            case x
            when Block, Func, Klass then x.name
            when Array then x.map { |arm| arm.is_a?(Array) ? "#{arm[0].respond_to?(:name) ? arm[0].name : arm[0]}->#{arm[2].is_a?(Func) ? arm[2].name : arm[2]}" : arm.to_s }.join(" | ")
            else x.to_s
            end
          end.join(", ")
          s << (i.term? ? "  #{i.op} #{a}\n" : "  #{i}#{i.ty ? ":#{i.ty}" : ''} = #{i.op}#{i.cond ? ".#{i.cond}" : ''} #{a}\n")
        end
      end
      s
    end
  end
end
