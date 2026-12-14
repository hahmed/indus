# Pinned original source effects -> ordinary pretyping Ruby/SSA + scalar C leaf.
# Consume CORE read-only; no C->managed callback and no in-application preparation.
require "json"
require "digest"
require "fileutils"
require "open3"
require_relative "execution"
require_relative "tables"
require_relative "bindings"
DateInit360Execution.assert_lease
gem "prism", "= 1.8.2"
raise "compiler/prepared/fresh output required" unless ARGV.size >= 3
compiler, prepared, out = ARGV.first(3).map { File.expand_path(_1) }
through = Integer(ARGV.fetch(3, "21"))
raise "unsupported source frontier" unless ([17, 19, 21, 24] + (25..183).to_a).include?(through)
raise "fresh output required" if File.exist?(out)
manifest = JSON.parse(File.read(File.join(prepared, "prefix.json")))
manifest.fetch("inputs").each { |path, sha| raise "prefix producer changed" unless Digest::SHA256.file(File.join(__dir__, path)).hexdigest == sha }
lib = File.join(prepared, "prefix.dylib")
raise "prefix binary changed" unless Digest::SHA256.file(lib).hexdigest == manifest.fetch("library_sha256")
raise "generated scalar C changed" unless Digest::SHA256.file(File.join(prepared, "prefix.c")).hexdigest == manifest.fetch("generated_c_sha256")
raise "profile changed" unless Digest::SHA256.file(manifest.fetch("profile_path")).hexdigest == manifest.fetch("profile_sha256")
rows = DateInit360SourceDetails.records(profile: manifest.fetch("profile_path"))
if through >= 31
  raise "sealed native float-bit transport required" unless manifest["scalar_float_transport"] == "native_static_double_memcpy_uint64_then_SSA_ffrom"
end
snapshot = -> { Dir.glob(File.join(compiler, "lib/**/*.{rb,s}")).sort.to_h { [_1.delete_prefix(compiler + "/"), Digest::SHA256.file(_1).hexdigest] } }
before = snapshot.call
raise "empty core snapshot" if before.empty?
require File.join(compiler, "lib/indus")
raise "immediate Symbol transport unsupported" if Indus::GC.pointer?(:sym)
registry = Indus::Native::Registry.new
library = Indus::Native::Library.new(lib)
signatures = {
  open: [[], :pointer], close: [[:pointer], :void], config: [[:pointer, :size_t, :size_t], :size_t],
  execute: [[:pointer], :size_t], verify: [[:pointer, :size_t, :size_t], :size_t],
  count: [[:pointer], :size_t], floats: [[:pointer], :size_t]
}
if through >= 31
  signatures[:float_ready] = [[:pointer], :size_t]
  signatures[:float_bits] = [[:pointer, :size_t], :size_t]
end
signatures.each do |name, (arguments, result)|
  registry.bind(:"dp_#{name}", library: library, symbol: "dp_#{name}", arguments: arguments, result: result)
end
registry.root(:date_source_prefix, allocate: :dp_open, release: :dp_close)
registry.managed_bind(:rb_rational_new2, operation: :rational_new2)
root_key = rows.fetch(16).fetch("root").fetch("key").to_sym
registry.permanent_root(root_key, type: :Rational)
integer_key = rows.fetch(18).fetch("root").fetch("key").to_sym
macros = rows.fetch(17).fetch("macro_operands")
macro_expression = macros.values.map(&:inspect).join(" * ")
registry.permanent_root(integer_key, type: :int) if through >= 19
# Temporary native-origin allocation refusal, NOT the original order-33 allocator.
registry.imported_class(:Date) if through >= 22
allocator_manifest = allocator_descriptor = native_tail = nil
if through >= 34
  native_tail = DateInit360Bindings.new(registry: registry, prepared: File.expand_path(ARGV.fetch(4)), profile_sha: manifest.fetch("profile_sha256"), records: rows, through: through)
end
if through == 33
  allocator_prepared = File.expand_path(ARGV.fetch(4))
  allocator_manifest = JSON.parse(File.read(File.join(allocator_prepared, "allocator.json")))
  allocator_manifest.fetch("inputs").each { |path, sha| raise "allocator producer changed" unless Digest::SHA256.file(File.join(__dir__, path)).hexdigest == sha }
  allocator_manifest.fetch("artifacts").each { |path, sha| raise "allocator artifact changed" unless Digest::SHA256.file(File.join(allocator_prepared, path)).hexdigest == sha }
  raise "allocator/profile mismatch" unless allocator_manifest.fetch("profile_sha256") == manifest.fetch("profile_sha256") && allocator_manifest.fetch("source_sha256") == DateInit360Import::SOURCE_SHA
  raise "allocator source registration mismatch" unless allocator_manifest.fetch("operations").first == rows.fetch(32)
  allocator_library = Indus::Native::Library.new(File.join(allocator_prepared, "inventory.dylib"))
  {open: [[], :pointer], close: [[:pointer], :void], register: [[:pointer, :size_t, :size_t], :size_t], verify: [[:pointer, :size_t, :size_t], :size_t], callback: [[:pointer, :size_t], :pointer], count: [[:pointer], :size_t]}.each do |name, (arguments, result)|
    registry.bind(:"da_#{name}", library: allocator_library, symbol: "da_#{name}", arguments: arguments, result: result)
  end
  registry.root(:date_allocator_inventory, allocate: :da_open, release: :da_close)
  allocator_row = rows.fetch(32)
  allocator_key = :"source_allocator_#{DateInit360Import::SOURCE_SHA}_#{allocator_row.fetch('source').fetch('offset')}"
  allocator_descriptor = registry.unavailable_allocator(allocator_key, owner: allocator_row.fetch("ir_op")[1].to_sym,
    source_function: allocator_row.fetch("source_function").fetch("name").to_sym, callback_key: :da_callback)
end
constant_rows = rows.select { _1.fetch("order").between?(25, through) && %w[ir_managed_const_alloc define_const_macro].include?(_1.fetch("ir_op").first) }
operations = DateInit360Tables.bind(registry) unless constant_rows.empty?
constant_bindings = constant_rows.to_h do |row|
  kind, owner, name = row.fetch("ir_op")
  type = kind == "ir_managed_const_alloc" ? [:arr, :str] : row.fetch("macro_value").fetch("kind") == "int" ? :int : :float
  key = :"source_const_#{DateInit360Import::SOURCE_SHA}_#{row.fetch('source').fetch('offset')}"
  constant = registry.managed_const(owner.to_sym, name.to_sym, key: key, type: type)
  [row.fetch("order"), constant]
end
context = "__native_root_address(:date_source_prefix)"
lines = ["__native_root_allocate(:date_source_prefix)"]
slots = rows.take(15).drop(1)
slots.each_with_index do |row, index|
  symbol = row.fetch("ir_op").fetch(2).to_sym.inspect
  lines << "raise 'prefix symbol configuration' unless __native_call(:dp_config, #{context}, #{index}, __handle(#{symbol})) == 0"
end
lines << "def __date_init_prefix"
lines << "raise 'original scalar prefix refused' unless __native_call(:dp_execute, #{context}) == 0"
lines << "raise 'source effect count/order' unless __native_call(:dp_count, #{context}) == 15"
slots.each_with_index do |row, index|
  symbol = row.fetch("ir_op").fetch(2).to_sym.inspect
  lines << "raise 'original source cache effect' unless __native_call(:dp_verify, #{context}, #{index}, __handle(#{symbol})) == 0"
end
args = rows.fetch(15).fetch("ir_op").fetch(3)
lines << "source_half = __native_managed_call(:rb_rational_new2, #{args.map(&:inspect).join(', ')})"
lines << "__native_permanent_register(#{root_key.inspect}, source_half)"
if through >= 19
  lines << "source_day = #{macro_expression}"
  lines << "__native_permanent_register(#{integer_key.inspect}, source_day)"
  lines << "source_day = nil"
end
if through >= 21
  lines << "raise 'original static infinity effects' unless __native_call(:dp_floats, #{context}) == 0"
  lines << "raise 'scalar source effect count' unless __native_call(:dp_count, #{context}) == 17"
end
lines += ["address = __handle(source_half)", "source_half = nil", "address", "end"]
lines << "def __date_init_root_address; __handle(__native_permanent_value(#{root_key.inspect})); end"
lines << "previous = __date_init_prefix"
3.times do
  lines += ["GC.start", "current = __date_init_root_address", "raise 'Rational did not move' if previous == current", "previous = current"]
end
value = "__native_permanent_value(#{root_key.inspect})"
lines += ["raise 'canonical class' unless #{value}.class.name == 'Rational'",
  "raise 'Numeric identity' unless #{value}.is_a?(Numeric)", "raise 'Comparable identity' unless #{value}.is_a?(Comparable)",
  "raise 'numerator' unless #{value}.numerator == #{args[0]}", "raise 'denominator' unless #{value}.denominator == #{args[1]}",
  "raise 'immutability' unless #{value}.frozen?", "raise 'public Rational factory' if Rational.respond_to?(:new)"]
lines << "raise 'Integer snapshot' unless __native_permanent_value(#{integer_key.inspect}) == #{macro_expression}" if through >= 19
if through >= 22
  rows[21, 3].each do |row|
    kind, name, parent = row.fetch("ir_op")
    if kind == "define_class" && [name, parent].all? { /\A[A-Z]\w*(::[A-Z]\w*)*\z/.match?(_1) }
      lines << "class #{name} < #{parent}; end"
    elsif row.fetch("ir_op") == ["include_module", "Date", "Comparable"]
      lines << "class Date; include Comparable; end"
    else
      raise "unsupported source declaration"
    end
  end
  lines += ["raise 'Date superclass' unless Date.superclass.name == 'Object'",
    "raise 'Error superclass' unless Date::Error.superclass.name == 'ArgumentError'",
    "raise 'Date inclusion' unless Date.ancestors.include?(Comparable)"]
end
helpers = constant_rows.select { _1.fetch("ir_op").first == "ir_managed_const_alloc" }.to_h { [_1.fetch("order"), DateInit360Tables.helper(_1, operations: operations)] }
lines.concat(helpers.values.map { _1.fetch(:ruby) })
unless constant_rows.empty?
  lines << "def __date_init_constants"
  constant_rows.each do |row|
    constant = constant_bindings.fetch(row.fetch("order"))
    owner, name = constant.owner, constant.name
    lines << "raise 'early constant presence' if #{owner}.const_defined?(#{name.inspect})"
    lines << "begin; #{owner}.const_get(#{name.inspect}); raise 'early constant read succeeded'; rescue NameError; end"
    expression = if helpers.key?(row.fetch("order"))
      helpers.fetch(row.fetch("order")).fetch(:name)
    elsif row.fetch("macro_value").fetch("kind") == "int"
      row.fetch("macro_value").fetch("value").inspect
    else
      slot = row.fetch("macro_value").fetch("slot")
      index = rows[19, 2].index { _1.fetch("ir_op")[1] == slot }
      raise "source float binding missing" unless index
      lines << "raise 'native float state' unless __native_call(:dp_float_ready, #{context}) == 0"
      "__ffrom(__native_call(:dp_float_bits, #{context}, #{index}))"
    end
    lines << "source_value = #{expression}"
    lines << "raise 'native float transport status' unless __native_call(:dp_float_ready, #{context}) == 0" if constant.root.type == :float
    lines << "__native_const_register(#{owner.inspect}, #{name.inspect}, source_value)"
    lines << "source_value = nil"
    lines << "raise 'late constant absence' unless #{owner}.const_defined?(#{name.inspect})"
  end
  lines += ["0", "end", "__date_init_constants"]
  # Only nonmanaged address diagnostics escape these getters across collection.
  helpers.each_key do |order|
    constant = constant_bindings.fetch(order)
    lines << "def __date_init_const_address_#{order}; __handle(__native_permanent_value(#{constant.root.key.inspect})); end"
    lines << "previous_#{order} = __date_init_const_address_#{order}"
  end
  3.times do
    lines << "GC.start"
    helpers.each_key do |order|
      lines << "current_#{order} = __date_init_const_address_#{order}"
      lines << "raise 'constant did not move' if previous_#{order} == current_#{order}"
      lines << "previous_#{order} = current_#{order}"
    end
  end
  constant_rows.each do |row|
    constant = constant_bindings.fetch(row.fetch("order"))
    value = "#{constant.owner}::#{constant.name}"
    root = "__native_permanent_value(#{constant.root.key.inspect})"
    lines << "raise 'constant/root identity' unless __handle(#{value}) == __handle(#{root})" unless constant.root.type == :float
    lines << "raise 'const_get identity' unless __handle(#{value}) == __handle(#{constant.owner}.const_get(#{constant.name.inspect}))" unless constant.root.type == :float
    if helpers.key?(row.fetch("order"))
      lines << "raise 'outer freeze' unless #{value}.frozen?"
      row.fetch("source_table").fetch("entries").each_with_index do |entry, index|
        element = "#{value}[#{index}]"
        if entry.nil?
          lines << "raise 'nil entry' unless #{element}.nil?"
        else
          lines += ["raise 'bytes' unless #{element} == #{entry.dump}", "raise 'element freeze' unless #{element}.frozen?", "raise 'encoding' unless #{element}.encoding.name == 'US-ASCII'"]
        end
      end
      index = row.fetch("source_table").fetch("entries").index { !_1.nil? }
      lines << "mutation_alias = #{value}"
      lines << "begin; mutation_alias[#{index}] = 'bad'; raise 'array mutated'; rescue FrozenError; end"
      lines << "begin; mutation_alias[#{index}].setbyte(0, 0); raise 'String mutated'; rescue FrozenError; end"
    elsif constant.root.type == :int
      lines << "raise 'source integer constant' unless #{value} == #{row.fetch('macro_value').fetch('value')}"
    else
      slot = row.fetch("macro_value").fetch("slot")
      index = rows[19, 2].index { _1.fetch("ir_op")[1] == slot }
      lines << "raise 'native float bits' unless __fbits(#{value}) == __native_call(:dp_float_bits, #{context}, #{index})"
      lines << "raise 'Float snapshot bits' unless __fbits(#{value}) == __fbits(#{root})"
    end
  end
end
if allocator_descriptor
  inventory = '__native_root_address(:date_allocator_inventory)'
  lines << '__native_root_allocate(:date_allocator_inventory)'
  lines << "raise 'original source allocator33 registration' unless __native_call(:da_register, #{inventory}, 0, __handle(:Date)) == 0"
  lines << "raise 'original source allocator33 callback/owner' unless __native_call(:da_verify, #{inventory}, 0, __handle(:Date)) == 0"
  lines << "raise 'original source allocator33 count' unless __native_call(:da_count, #{inventory}) == 1"
  lines << "__native_allocator_register(#{allocator_descriptor.key.inspect}, __native_call(:da_callback, #{inventory}, 0))"
  lines << 'GC.start'
  lines << "begin; __native_allocator_register(#{allocator_descriptor.key.inspect}, __native_call(:da_callback, #{inventory}, 0)); raise 'VM allocator duplicate accepted'; rescue RuntimeError => error; raise 'wrong duplicate diagnostic' unless error.message == 'native allocator already registered'; end"
  lines << "raise 'native registration changed' unless __native_call(:da_verify, #{inventory}, 0, __handle(:Date)) == 0 && __native_call(:da_count, #{inventory}) == 1"
end
lines.concat(native_tail.emit) if native_tail
lines << "puts 'SOURCE_PREFIX_THROUGH_#{through}_COMPLETE_NOT_FULL_DATE_INIT_FEATURE_LOADED_FALSE'"
lines << "puts 'PREFIX_ONLY_next_order_#{through + 1}_NOT_require_date'"
if [32, 33, 145].include?(through)
  refusal = case through
  when 32 then 'UNSUPPORTED_ORIGINAL_SOURCE_EFFECT_order33_original_Date_allocator_requires_explicit_unavailable_registration'
  when 33 then 'UNSUPPORTED_ORIGINAL_SOURCE_EFFECT_order34_Date_valid_jd_requires_original_deferred_method_registration'
  else 'UNSUPPORTED_ORIGINAL_SOURCE_EFFECT_order146_singleton_undef_requires_verified_VM_call_path'
  end
  lines << "raise #{refusal.dump}"
  lines << "puts 'UNREACHABLE_AFTER_UNSUPPORTED_SOURCE_EFFECT'"
end
lines << "0"
source = lines.join("\n") + "\n"
FileUtils.mkdir_p(out)
require_date = ARGV[5] == "require-date"
raise "unknown Date execution mode" if ARGV[5] && !require_date
wrapper_sha = nil
if require_date
  raise "all183 required before ordinary require" unless through == 183
  wrapper = File.join(__dir__, "vendor/date.rb")
  wrapper_sha = Digest::SHA256.file(wrapper).hexdigest
  raise "original Date wrapper changed" unless wrapper_sha == native_tail.manifest.fetch("cruby_method_effects").fetch("wrapper_sha256")
  initializer = lines.reject { _1.start_with?("puts 'SOURCE_PREFIX_THROUGH_", "puts 'PREFIX_ONLY_next_order_") }.join("\n") + "\n"
  adapter = File.join(out, "source-date-core.rb")
  File.write(adapter, initializer)
  registry.feature("date_core.so", path: adapter)
  registry.feature_alias("date_core", of: "date_core.so")
  ENV["INDUS_LOAD_PATH"] = File.join(__dir__, "vendor")
  source = <<~RUBY
    require 'date'
    require 'date'
    require 'date_core'
    GC.start
    puts Date::VERSION
    puts Date::MONTHNAMES[1]
    puts Date.respond_to?(:valid_jd?)
    puts DateTime.respond_to?(:today)
    puts Date.private_method_defined?(:initialize)
    puts Date.private_method_defined?(:initialize_copy)
    puts Date::Infinity.superclass.name
    puts 'UNCHANGED_REQUIRE_DATE_WRAPPER_BODY_FINISHED_NOT_DATE_INSTANCE_COMPUTATION'
    0
  RUBY
  FileUtils.cp(wrapper, File.join(out, "original-date.rb"))
end
File.write(File.join(out, "program.rb"), source)
if require_date
  stdout, stderr, status = Open3.capture3(RbConfig.ruby, '-e', "gem 'date', '=3.6.0'; load ARGV.fetch(0)", File.join(out, 'program.rb'))
  File.write(File.join(out, 'cruby.stdout'), stdout)
  File.write(File.join(out, 'cruby.stderr'), stderr)
  raise 'original Date wrapper reference failed' unless status.success?
end
File.write(File.join(out, "source-records.json"), JSON.pretty_generate(rows))
File.write(File.join(out, "consumer-core.json"), JSON.pretty_generate(before))
File.write(File.join(out, "component.json"), JSON.pretty_generate(manifest))
File.write(File.join(out, "allocator-component.json"), JSON.pretty_generate(allocator_manifest)) if allocator_manifest
File.write(File.join(out, "bindings-component.json"), JSON.pretty_generate(native_tail.manifest)) if native_tail
%w[run.rb import.rb prepare_prefix.rb profile.rb source-effects.json execution.rb tables.rb source_details.rb bindings.rb prepare_methods.rb method_imports.json method_effects.rb].each { FileUtils.cp(File.join(__dir__, _1), File.join(out, _1)) }
File.write(File.join(out, "execution-runtime.json"), JSON.pretty_generate({ ruby: RUBY_DESCRIPTION, json: JSON::VERSION, prism: Prism::VERSION }))
unit = Indus.compile(source, file: File.join(out, "program.rb"), native: registry)
File.write(File.join(out, "program.ir"), unit.funcs.map(&:dump).join("\n"))
File.binwrite(File.join(out, "program.bin"), unit.code)
root = registry.fetch_permanent_root(root_key)
offset = unit.globals.fetch(root.slot)
tid = unit.asm.gc_globals.find { _1[0] == offset }&.last
descriptor = tid && unit.asm.gc_table.types[tid]
klass = unit.lower.classes.fetch(:Rational)
raise "noncanonical Rational" unless klass.superclass.name == :Numeric && descriptor == [3, klass.size, 0]
if through >= 19
  integer = registry.fetch_permanent_root(integer_key)
  raise "scanned immediate Integer" if unit.asm.gc_globals.any? { _1[0] == unit.globals.fetch(integer.slot) }
end
constant_proofs = constant_bindings.map do |order, constant|
  slots = [constant.root.slot, constant.slot]
  stores = unit.funcs.flat_map(&:all).select { _1.op == :gset && slots.include?(_1.args[0]) && _1.permanent_root }
  raise "constant must publish exactly same SSA value to both slots" unless stores.size == 2 && stores[0].args[1].equal?(stores[1].args[1]) && stores.all? { _1.args[1].ty == constant.root.type }
  roots = slots.map do |slot|
    offset = unit.globals.fetch(slot)
    tid = unit.asm.gc_globals.find { _1[0] == offset }&.last
    desc = tid && unit.asm.gc_table.types[tid]
    if constant.root.type == [:arr, :str]
      raise "wrong precise table root" unless desc && desc[0] == 1 && unit.asm.gc_table.types[desc[1]] == [0]
    else
      raise "scanned scalar constant" if tid
    end
    { slot: slot, offset: offset, tid: tid, descriptor: desc }
  end
  { order: order, root_key: constant.root.key, type: constant.root.type, slots: roots }
end
[:__date_init_prefix, (:__date_init_constants unless constant_rows.empty?)].compact.each do |name|
  helper = unit.funcs.find { _1.name == name }
  raise "managed helper result #{name}" unless %i[int int?].include?(helper.rtype) && helper.all.select { _1.op == :ret }.all? { %i[int nil].include?(_1.args.first.ty) }
end
unit.funcs.each do |function|
  function.all.select { _1.op == :native_call }.each do |instruction|
    raise "managed pointer passed to scalar C leaf" if instruction.args.drop(1).any? { _1.is_a?(Indus::Inst) && Indus::GC.pointer?(_1.ty) }
  end
end
allocator_proof = nil
if allocator_descriptor
  stores = unit.funcs.flat_map(&:all).select { _1.op == :gset && _1.allocator_registration == allocator_descriptor }
  raise 'expected real VM callback stores, including duplicate guarded path' unless stores.size == 2 && stores.all? { _1.args[1].ty == :int && _1.args[1].op == :native_call && _1.args[1].args.first.equal?(registry.fetch(:da_callback)) }
  [allocator_descriptor.slot, allocator_descriptor.active_slot].each do |slot|
    raise 'native callback word incorrectly scanned' if unit.asm.gc_globals.any? { _1[0] == unit.globals.fetch(slot) }
  end
  allocator_proof = { descriptor: allocator_descriptor.to_h, pointer_slot_offset: unit.globals.fetch(allocator_descriptor.slot), active_slot_offset: unit.globals.fetch(allocator_descriptor.active_slot), actual_native_pointer_getter: :da_callback, callbacks_invoked: 0, native_registration_verified_before_VM_publication: true, runtime_one_shot_checked_after_GC: true }
end
raise "core changed during compile" unless snapshot.call == before
File.write(File.join(out, "proof.json"), JSON.pretty_generate({
  role: "source_EFFECTS_1_to_#{through}_COMPILE_AUDIT_NOT_RUNTIME_ACCEPTANCE", canonical_core: true,
  mode: require_date ? 'UNCHANGED_ORIGINAL_DATE_RB_REQUIRE' : 'SOURCE_EFFECTS_ONLY', original_wrapper_sha256: wrapper_sha,
  source_sha256: DateInit360Import::SOURCE_SHA, source_plan_sha256: DateInit360Import::MODEL_SHA,
  descriptor: descriptor, constants: constant_proofs, allocator: allocator_proof, native_bindings: native_tail&.audit(unit), through_original_order: through,
  next_original_order: through + 1, feature_may_be_marked_loaded: false,
  macro_operands: macros, generated_integer_expression: macro_expression,
  scalar_float_transport: manifest["scalar_float_transport"],
  managed_C_callbacks: 0, managed_pointers_passed_to_C: 0,
  planned_explicit_collections: (constant_rows.empty? ? 3 : 6) + (allocator_descriptor || native_tail ? 1 : 0) + (require_date ? 1 : 0),
  proof_is_compile_audit_use_runtime_log_for_execution: true
}))
if require_date
  saved_stdout = STDOUT.dup
  begin
    STDOUT.flush
    STDOUT.reopen(File.join(out, 'indus.stdout'), 'w')
    result = Indus::Metal.run(unit)
    STDOUT.flush
  ensure
    STDOUT.reopen(saved_stdout)
    saved_stdout.close
  end
  raise 'whole Date require returned nonzero' unless result == 0
  raise 'whole Date wrapper CRuby output mismatch' unless File.binread(File.join(out, 'cruby.stdout')) == File.binread(File.join(out, 'indus.stdout'))
else
  raise 'source execution returned nonzero' unless Indus::Metal.run(unit) == 0
end
raise "core changed during execution" unless snapshot.call == before
File.write(File.join(out, 'runtime.json'), JSON.pretty_generate({
  role: require_date ? 'LITERAL_ORIGINAL_REQUIRE_DATE_AND_WRAPPER_COMPLETED_CRUBY_MATCH' : 'SOURCE_EFFECTS_EXECUTED',
  through_original_order: through, feature_may_be_marked_loaded: require_date,
  actual_native_method_or_allocator_callbacks_invoked: 0,
  conditional_require_runtime_rollback_or_retry_earned: false,
  original_wrapper_sha256: wrapper_sha
}))
