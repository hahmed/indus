# Indus: Ruby -> SSA -> arm64. No C, no LLVM, no assembler, no linker.
#
#   lib/indus/ir.rb       SSA values, blocks, functions, classes
#   lib/indus/pretype.rb  coarse kinds over the AST, before lowering (receiver kinds for blocks/send)
#   lib/indus/lower.rb    Prism AST -> SSA
#   lib/indus/types.rb    type inference (int/float/arrays/classes/poly), conversions
#   lib/indus/passes.rb   SSA passes (trivial phis, return sinking, accumulator loops)
#   lib/indus/peephole.rb string peepholes (byte compare, in-place append)
#   lib/indus/escape.rb   escape analysis -> stack objects, loop regions
#   lib/indus/gc.rb       the collector's compile-time half: type descriptors, frame maps
#   lib/indus/rt/         what rides into every binary: runtime.s (primitives, assembled
#                         once by tools/build-rt into blob.rb) and the Ruby preludes
#                         gc.rb (the collector), core.rb (String/dyn helpers), grisu.rb
#   lib/indus/asm.rb      arm64 encoder
#   lib/indus/regalloc.rb linear-scan register allocation over dataflow liveness
#   lib/indus/codegen.rb  layout, frames, instruction selection
#   lib/indus/metal.rb    run in-process; hosts the resident compiler for seams
#   lib/indus/macho.rb    standalone Mach-O writer
#   lib/indus/elf.rb      standalone Linux ELF writer
#
# test/check    every test/programs/*.rb and bench/*.rb prints what CRuby prints
# tools/sieve   pour programs through; see what compiles and what blocks the rest
# See experiments/ for how it got here.
gem "prism", "= 1.8.2" rescue nil
require "prism"
require "fiddle"
require_relative "indus/native"
%w[ir regex loader pretype lower types ranges passes peephole escape gc magic rt/blob asm context regalloc codegen metal macho elf].each { require_relative "indus/#{_1}" }

module Indus
  # everything a compiled program knows about itself: enough for the
  # resident compiler to add to it later
  Unit = Struct.new(:code, :asm, :lower, :funcs) do
    def seams = asm.seams
    def globals = asm.globals
    def label(n) = asm.labels.fetch(n)
  end

  # standalone: nil (run in-process via libc write), :darwin or :linux
  PRELUDE_GC = File.read(File.join(__dir__, "indus/rt/gc.rb"))
  PRELUDE_CORE = %w[grisu core source_values big format enum libm regex pack context fiber].map { File.read(File.join(__dir__, "indus/rt/#{_1}.rb")) }.join("\n")

  # require_relative "x" / require "./x" splice the file in, once, where the call is (a
  # program is one compilation unit). require of a library name: a few are built in (set is
  # a prelude class; json/time... are not), the rest refuse with the name.
  # `thread` resolves to the bounded Ruby implementation in stdlib/thread.rb;
  # Queue and interleaving-dependent operations still refuse.
  BUILTIN_LIBS = %w[set fiber].freeze # compiler/prelude implementations
  # `require "x"` resolves like CRuby: the prelude's builtins, then the pure-Ruby standard library
  # (RbConfig's rubylibdir) and $LOAD_PATH entries (INDUS_LOAD_PATH, colon-separated). The library
  # is compiled as user code: the compiler takes it or refuses at a line.
  def self.load_path
    @load_path ||= begin
      require "rbconfig"
      gems = Dir[File.join(Gem.default_dir, "gems", "*", "lib")].sort # the bundled gems' pure-Ruby parts (abbrev, benchmark, ostruct, erb, ...)
      # lib/indus/stdlib first: Indus's own versions of files CRuby generates or implements in C (rbconfig, ...)
      ([File.join(__dir__, "indus", "stdlib")] + ENV["INDUS_LOAD_PATH"].to_s.split(":") + [RbConfig::CONFIG["rubylibdir"], *gems]).reject(&:empty?).uniq
    end
  end
  class RequireError < StandardError; end

  def self.expand_required_file(path, seen, native: nil, source: nil)
    source ||= File.read(path)
    check_native_require_globals(source) if native
    expand_requires(source, File.dirname(path), seen, file: path, native: native)
  rescue RequireError => error
    raise RequireError, "#{File.basename(path)} -> #{error.message}"
  end

  def self.expand_requires(src, dir, seen = {}, file: nil, native: nil)
    parsed = Prism.parse(src)
    raise RequireError, "syntax error: #{parsed.errors.first.message}" unless parsed.success?
    statements = parsed.value.statements.body
    calls = []
    locations = []
    visit = ->(node) do
      if file
        case node
        when Prism::SourceFileNode then locations << [node.location, file.dump]
        when Prism::SourceLineNode then locations << [node.location, node.location.start_line.to_s]
        when Prism::CallNode
          if node.name == :__dir__ && node.receiver.nil? && node.arguments.nil? && !node.block
            locations << [node.location, File.expand_path(dir).dump]
          end
        end
      end
      if node.is_a?(Prism::CallNode) && node.receiver.nil? && %i[require require_relative].include?(node.name)
        # Leave non-top-level loads in the AST. Lowering records a refusal
        # on their instruction, checked only after reachability is settled.
        args = node.arguments&.arguments
        feature = args&.size == 1 && args.first.is_a?(Prism::StringNode) &&
          node.name == :require && !node.block && native&.find_feature(args.first.unescaped)
        # An empty adapter has no declaration or initialization actions to move.
        # Its require identity still needs a runtime flag when conditionally loaded.
        return if !statements.include?(node) && !(feature && empty_native_feature?(feature))
        unless args&.size == 1 && args.first.is_a?(Prism::StringNode) && !node.block
          raise RequireError, "line #{node.location.start_line}: #{node.name} needs one literal path"
        end
        calls << node
      end
      node.compact_child_nodes.each { visit.call(_1) }
    end
    visit.call(parsed.value)
    replacements = calls.map do |node|
      replacement = expand_require(node.name == :require_relative, node.arguments.arguments.first.unescaped, dir, seen, native: native)
      [node.location, replacement]
    end
    result = src.b
    (replacements + locations).sort_by { |location, _| location.start_offset }.reverse_each do |location, replacement|
      result = result.byteslice(0, location.start_offset) + replacement.b + result.byteslice(location.end_offset..)
    end
    result.force_encoding(src.encoding)
  end

  # Expand loads newly exposed by an already-declared namespace guard. Unknown
  # conditions retain the ordinary runtime-load refusal; no branch is guessed.
  def self.expand_closed_requires(src, seen, native)
    loop do
      ast = Prism.parse(src).value
      opaque = native.class_contracts.select { |_, allocator| allocator.nil? }.keys
      names = Namespaces.new(opaque_classes: opaque).index(ast)
      replacements = ast.statements.body.filter_map do |node|
        next unless node.is_a?(Prism::IfNode) && node.predicate.is_a?(Prism::DefinedNode) && names.definitely_defined_at?(node.predicate.value, [])
        body = node.statements&.body || []
        loads = body.grep(Prism::CallNode).select { !_1.receiver && %i[require require_relative].include?(_1.name) }
        next if loads.empty?
        raise RequireError, "guarded require_relative needs original file identity" if loads.any? { _1.name == :require_relative }
        expanded = expand_requires(node.statements.location.slice, Dir.pwd, seen, native: native)
        [node.location, expanded]
      end
      return src if replacements.empty?
      result = src.b
      replacements.reverse_each do |location, replacement|
        result = result.byteslice(0, location.start_offset) + replacement.b + result.byteslice(location.end_offset..)
      end
      src = result.force_encoding(src.encoding)
    end
  end

  def self.check_native_require_globals(source)
    visit = ->(node) do
      if node.class.name.start_with?("Prism::GlobalVariable") && node.name.to_s.start_with?("$__indus_empty_feature_")
        raise RequireError, "native require identity globals are reserved"
      end
      node.compact_child_nodes.each { visit.call(_1) }
    end
    visit.call(Prism.parse(source).value)
  end

  def self.empty_native_feature?(feature)
    ast = Prism.parse(feature.source)
    ast.success? && ast.value.statements.body.empty? && !ast.data_loc
  end

  def self.expand_require(rel, name, dir, seen, native: nil)
    if !rel && (feature = native&.find_feature(name))
      if empty_native_feature?(feature)
        identities = seen[:empty_native_features] ||= {}
        identity = identities[feature.path] ||= identities.size
        flag = "$__indus_empty_feature_#{identity}"
        return "(if #{flag}; false; else; #{flag} = true; true; end)"
      end
      return "false" if seen[feature.path]
      seen[feature.path] = true
      return "\n" + expand_required_file(feature.path, seen, native: native, source: feature.source) + "\ntrue\n"
    end
    if !rel && !name.start_with?(".", "/")
      return "true" if BUILTIN_LIBS.include?(name)
      path = load_path.map { |d| File.join(d, name.end_with?(".rb") ? name : "#{name}.rb") }.find { File.file?(_1) }
      raise RequireError, "require '#{name}': no Ruby source found; native extensions are not supported (searched #{load_path.size} load-path entries)" unless path
    else
      path = File.expand_path(name.end_with?(".rb") ? name : "#{name}.rb", dir)
      raise RequireError, "#{rel ? 'require_relative' : 'require'} '#{name}': no such file #{path}" unless File.file?(path)
    end
    path = File.expand_path(path)
    identity = File.realpath(path)
    return "false" if seen[identity]
    seen[identity] = true
    "\n" + expand_required_file(path, seen, native: native) + "\ntrue\n"
  end

  def self.check_refusal(instruction)
    reason = instruction.load_refusal
    return unless reason
    if reason == :class_family_freeze
      type = instruction.ty
      return if type.is_a?(Array) && %i[arr hash].include?(type[0])
      reason = "class-family bootstrap cannot prove freezing a value rather than a namespace"
    end
    raise RequireError, reason
  end

  def self.compile(src, standalone: nil, file: nil, native: nil)
    raise Native::Error, "native calls support only in-process compilation" if native && standalone
    native&.seal
    check_native_require_globals(src) if native
    seen = {}
    dir = file ? File.dirname(File.expand_path(file)) : Dir.pwd
    src = expand_requires(src, dir, seen, file: file || "main.rb", native: native)
    src = expand_closed_requires(src, seen, native) if native
    src = Loader.expand_autoloads(src, Dir.pwd, seen, native: native)
    user_src = src
    src = PRELUDE_CORE + "\n" + src          # Float#to_s and friends, in Ruby
    src = PRELUDE_GC + "\n" + src if GC.enabled? # the collector rides along as Ruby
    Lower.prelude_lines = src.count("\n") - user_src.count("\n") # __LINE__ counts from the user's first line
    Types.reset!
    lower = Lower.new(src)
    lower.native_registry = native
    funcs = lower.run
    funcs.each { Passes.trivial_phis(_1) } # dead statement-valued phis would confuse typing
    Types.standalone = standalone
    Types.run(funcs, lower.classes, lower)
    funcs = Passes.prune(funcs)
    Types.validate_native(funcs, lower.classes)
    native&.validate_allocations(funcs, lower.classes)
    if lower.eager_thread_used && funcs.any? { |f| f.name.to_s == "Fiber.current" }
      raise "Fibers with Thread.new require real thread-local execution contexts; not supported yet"
    end
    funcs.each do |f|
      f.all.each { check_refusal(_1) }
    end
    funcs.each { |f| raise f.unbound_yield if f.unbound_yield && f.name != :main }
    funcs.each { Passes.run(_1) unless ENV["NOPASS"] }
    funcs.each { Peephole.run(_1) unless ENV["NOPEEP"] }
    funcs.each { Ranges.run(_1) unless ENV["NORANGES"] } # overflow checks that cannot fire
    GC.mark_allocators(funcs)
    Escape.run(funcs, lower.classes, lower.user_family_defs) unless ENV["NOESCAPE"]
    $stderr.puts funcs.map(&:dump) if ENV["DUMP"]
    asm = Asm.new
    asm.instance_variable_set(:@native_registry, native)
    asm.gc_table = GC::Table.new(lower.classes, native: native, asm: asm)
    asm.write_addr = Metal::LIBC["write"].to_i unless standalone
    (asm.mmap_addr = Metal::LIBC["mmap"].to_i; asm.munmap_addr = Metal::LIBC["munmap"].to_i) unless standalone
    asm.libm = %i[sin cos pow cbrt hypot log2 log10 log exp atan2 atan tan asin acos clock_gettime open creat read write close unlink exit mprotect].to_h { [_1, Metal::LIBC[_1.to_s].to_i] } unless standalone
    asm.os = standalone
    asm.emit_start_linux if standalone == :linux
    funcs.each { Codegen.new(asm, lower.classes, funcs).func(_1) }
    native&.callbacks&.each do |callback|
      label = callback.fetch(:label)
      raise Native::Error, "native callback label collision" if asm.labels.key?(label)
      asm.label(label)
      asm.mov(0, callback.fetch(:argument))
      asm.ret
    end
    Context.emit_runtime_switch(asm) if funcs.any? { |f| f.all.any? { |i| %i[context_switch context_switch_value].include?(i.op) || (i.op == :adrlbl && i.args[0] == :__context_bootstrap) } }
    asm.emit_runtime_blob
    asm.emit_overflow_trap
    asm.emit_gc_tables if GC.enabled?
    asm.emit_syscalls(standalone || :darwin) # write/mmap entry points exist in-process too
    raise "this program has a seam (class_eval); a standalone binary needs the resident compiler" if standalone && !asm.seams.empty?
    code = asm.resolve!
    if native&.callbacks&.any? && code.bytesize > (1 << 20)
      raise Native::Error, "native callback units currently require code and data within the 1 MiB ADR range"
    end
    Unit.new(code, asm, lower, funcs)
  end

  def self.ivars_in(node, out = [])
    return out unless node.is_a?(Prism::Node)
    out << node.name if node.is_a?(Prism::InstanceVariableReadNode) || node.is_a?(Prism::InstanceVariableWriteNode) || node.is_a?(Prism::InstanceVariableOrWriteNode) || node.is_a?(Prism::InstanceVariableOperatorWriteNode) || node.is_a?(Prism::InstanceVariableAndWriteNode)
    node.compact_child_nodes.each { ivars_in(_1, out) }
    out.uniq
  end

  def self.diff_tables((iv0, c0), (iv1, c1), typed_only = false)
    out = []
    iv1.each { |k, h| h.each { |ix, t| out << "#{k} ivar #{ix}: #{iv0.dig(k, ix).inspect} -> #{t.inspect}" if iv0.dig(k, ix) != t && !(typed_only && iv0.dig(k, ix).nil?) } }
    c1.each { |k, t| out << "#{k}: #{c0[k].inspect} -> #{t.inspect}" if c0[k] != t && !(typed_only && c0[k].nil?) }
    out.join(", ")
  end

  # The resident compiler: compile one redefined method against the running
  # program's types, place it in new executable memory, return its address.
  # Calls out of the new code go through absolute addresses into the old.
  def self.compile_method(unit, base, klass, d)
    old = klass.find_method(d.name) or raise "class_eval at run time: #{klass.name}##{d.name} is new; only a method the program already has can be redefined (nothing could call a new one)"
    old = old.primary || old
    ivars_in(d).each { |iv| klass.claim_spare(iv) unless klass.ivars.include?(iv) } # a new ivar: a spare slot
    f = unit.lower.lower_method(klass, d, old)
    Passes.trivial_phis(f)
    # library functions the new code needs that the program never did: compiled into the same blob (typed already; pruned before)
    callees = ->(g) { g.all.flat_map { |i| i.op == :call || i.op == :zcheck ? [i.args[0]] : i.op == :pcall || i.op == :sendsw ? i.args[0].filter_map { _2 == :call ? _3 : nil } : i.op == :dsend ? i.args.grep(Func) : [] }.uniq }
    # typing turns method calls into library calls, which may need further library functions: to a fixpoint
    extra = []
    before = Types.snapshot
    loop do
      Types.run([f, *extra], unit.lower.classes)
    if f.rtype == :dyn && old.rtype != :dyn # the callers expect the old return type: narrow at every return (a trap when the value is something else)
        conv = { int: :__dyn_int, int?: :__dyn_int, str: :__dyn_str, float: :__dyn_float }[old.rtype] or raise "redefinition of #{klass.name}##{d.name} returns a dynamic value where the program expects #{old.rtype.inspect}; not supported yet"
        cf = unit.lower.demand(conv)
        f.blocks.each do |b|
          b.insts = b.insts.flat_map do |i|
            next [i] unless i.op == :ret
            c = Inst.new(:call, [cf, i.args[0]]); c.ty = old.rtype; c.block = b
            i.args[0] = c; [c, i]
          end
        end
        f.rtype = old.rtype
      end
      work = [f, *extra].flat_map(&callees); added = false
      until work.empty?
        g = work.pop
        next if extra.include?(g) || unit.funcs.include?(g) || g.equal?(f)
        raise "redefinition of #{klass.name}##{d.name} calls #{g.name}, which has no body in this program" if g.blocks.empty?
        extra << g; added = true; work.concat(callees.(g))
      end
      break unless added
    end
    Types.validate_native([f, *extra], unit.lower.classes)
    after = Types.snapshot
    # world-age, type edition: a slot the program typed and compiled against cannot change (dependents would need
    # recompiling). A slot never typed (nil: no code ever wrote it) may take a type now -- its only readers are new.
    unless (bad = diff_tables(before, after, true)).empty?
      raise "redefinition of #{klass.name}##{d.name} changes a type the program was compiled against (#{bad}); not supported yet"
    end
    # a library function reached only through a raise path whose argument never got a type here (nothing in the new code
    # raises into it) cannot be compiled and cannot be called: it goes with the ones the main unit has
    extra.reject! { |g| g.params.each_index.any? { |k| g.ptypes[k].nil? } && g.all.any? { |i| %i[eputs_v puts_v p_v].include?(i.op) } }
    $stderr.puts "seam extras: #{extra.map(&:name).inspect}" if ENV["SEAM_LOG"]
    [f, *extra].each do |g|
      raise "context captures in runtime-compiled code need per-unit type maps" if g.all.any? { |i| i.op == :context_capture }
      raise Native::Error, "native calls unsupported in runtime method recompilation" if g.all.any? { |i| i.op == :native_call }
      raise Native::Error, "native allocation unsupported in runtime method recompilation" if g.all.any? { |i| i.op == :onew && i.args[0].native_origin }
      g.all.each { check_refusal(_1) }
      Passes.run(g)
    end
    [f, *extra].each { Peephole.run(_1) unless ENV["NOPEEP"] }
    extra.each { Ranges.run(_1) unless ENV["NORANGES"] }
    GC.mark_allocators(unit.funcs + [f, *extra])
    Escape.run(unit.funcs + [f, *extra], unit.lower.classes) unless ENV["NOESCAPE"] # the callees' summaries are needed
    raise "redefinition changed #{f.name}'s signature" unless f.ptypes == old.ptypes && f.rtype == old.rtype
    asm = Asm.new
    asm.gc_table = unit.asm.gc_table
    asm.write_addr = Metal::LIBC["write"].to_i
    asm.mmap_addr = unit.asm.mmap_addr; asm.munmap_addr = unit.asm.munmap_addr; asm.libm = unit.asm.libm; asm.os = unit.asm.os
    asm.externs = unit.asm.labels.transform_values { base + _1 * 4 }
    asm.instance_variable_set(:@globals, unit.globals) # same slots, bounded by the running unit's reservation
    asm.globals_capacity = unit.asm.globals_bytes
    f.name = :"#{old.name}@#{unit.seams.size}" # fresh label
    asm.label(:__text_base)
    $stderr.puts f.dump if ENV["DUMP"]
    [f, *extra].each { Codegen.new(asm, unit.lower.classes).func(_1) }
    asm.emit_overflow_trap            # checked arithmetic branches here (b.vs is pc-relative: per unit)
    asm.emit_gc_tables if GC.enabled? # this unit's frame maps, with the (grown) type table
    code = asm.resolve!
    [code, asm.labels.fetch(f.name) * 4, f, GC.enabled? ? asm.labels.fetch(:__gc_tables) * 4 : nil]
  end
end
