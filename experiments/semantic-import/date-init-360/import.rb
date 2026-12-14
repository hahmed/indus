# Closed source-effect -> pretyping SSA adapter. No native VALUE ABI/callback.
require 'json'
require 'digest'
module DateInit360Import
  class Refusal < StandardError; end
  SOURCE_SHA = 'f96d2c694804a9a36e91f34ff0d747b36ddff9a3e20f6e286ffb17030efe2d31'
  MODEL_SHA = 'ff965e079d240fdbc827057de0f9b32f59b6c8894e51cd0fb66f32267d227311'
  TARGET = { 'NDEBUG'=>true, 'HAVE_RB_EXT_RACTOR_SAFE'=>true,
    'LONG_MAX_DIV_DAY_GT_NS'=>true, 'HAVE_LONG_LONG'=>true }.freeze

  def self.load_profile(path)
    profile = JSON.parse(File.binread(path))
    cpp = File.binread(File.join(File.dirname(path),'preprocessed.c'))
    raise Refusal, 'preprocessed evidence changed' unless Digest::SHA256.hexdigest(cpp) == profile.fetch('preprocessed_sha256')
    raise Refusal, 'profile source mismatch' unless profile.fetch('source_sha256') == SOURCE_SHA
    %w[NDEBUG RACTOR LONG_BRANCH LONGLONG].each do |name|
      raise Refusal, "actual preprocessing mismatch #{name}" unless cpp.include?("DATE_PROFILE_#{name}_TRUE") && !cpp.include?("DATE_PROFILE_#{name}_FALSE")
    end
    raise Refusal, 'Rational macro evidence missing' unless cpp.match?(/half_days_in_day\s*=\s*rb_rational_new\s*\(/)
    profile.fetch('headers').each do |relative, sha|
      raise Refusal, 'target header changed' unless Digest::SHA256.file(File.join(profile.fetch('header_root'),relative)).hexdigest == sha
    end
    profile['evidence_path'] = File.expand_path(path)
    profile.freeze
  end

  def self.records(profile:)
    profile = load_profile(profile) if profile.is_a?(String)
    raise Refusal, 'actual target profile required (not host defaults)' unless profile.frozen? && profile.fetch('macros') == TARGET && profile.fetch('validated_by_preprocessor') == true
    source = File.binread(File.join(__dir__,'vendor/date_core.c'))
    model = File.binread(File.join(__dir__,'source-effects.json'))
    raise Refusal, 'Date source changed' unless Digest::SHA256.hexdigest(source) == SOURCE_SHA
    raise Refusal, 'Date source effect model changed' unless Digest::SHA256.hexdigest(model) == MODEL_SHA
    offsets = [0]
    source.lines.each { offsets << offsets.last + _1.bytesize }
    JSON.parse(model).fetch('ordered_ir_ops').map do |original|
      row = Marshal.load(Marshal.dump(original))
      start = offsets.fetch(row.fetch('line') - 1)
      finish = source.index(';', start) or raise Refusal, 'missing source statement terminator'
      text = source.byteslice(start, finish + 1 - start)
      row['source'] = { 'sha256'=>SOURCE_SHA, 'function'=>'Init_date_core',
        'offset'=>start, 'length'=>text.bytesize, 'statement'=>text,
        'statement_sha256'=>Digest::SHA256.hexdigest(text) }
      if row['order'] == 16
        match = text.match(/\A\s*half_days_in_day\s*=\s*rb_rational_new2\(INT2FIX\((-?\d+)\),\s*INT2FIX\((-?\d+)\)\);\s*\z/)
        raise Refusal, 'original Rational callsite changed' unless match
        args = match.captures.map { Integer(_1,10) }
        raise Refusal, 'source operands/model disagreement' unless row['ir_op'] == ['ir_managed_alloc','half_days_in_day','Rational.__private_new2',args]
        row['callee_abi'] = { 'source'=>'VALUE rb_rational_new2(VALUE, VALUE)',
          'resolved_macro_callee'=>'rb_rational_new', 'lowering'=>'managed_SSA_NOT_C_call',
          'arguments'=>['INT2FIX Integer literal','INT2FIX Integer literal'],
          'result'=>'canonical managed Rational', 'effects'=>['managed_allocation','may_raise'] }
      elsif row['order'] == 18
        names = row.fetch('ir_op').fetch(3)
        raise Refusal, 'original integer macro expression changed' unless text.gsub(/\s/,'') == 'day_in_nanoseconds=LONG2NUM((long)DAY_IN_SECONDS*SECOND_IN_NANOSECONDS);' && names == %w[DAY_IN_SECONDS SECOND_IN_NANOSECONDS]
        values = names.map do |name|
          definitions = source.scan(/^#define #{Regexp.escape(name)} (\d+)$/).flatten
          raise Refusal, 'ambiguous source integer macro' unless definitions.size == 1
          Integer(definitions.first,10)
        end
        cpp = File.binread(File.join(File.dirname(profile.fetch('evidence_path')),'preprocessed.c'))
        expected = /day_in_nanoseconds\s*=\s*rb_long2num_inline\(\(long\)#{values[0]}\s*\*\s*#{values[1]}\)/
        raise Refusal, 'actual integer macro expansion mismatch' unless cpp.match?(expected)
        raise Refusal, 'integer macro product exceeds admitted immediate range' unless values.all? { _1.abs < 2**61 } && values.reduce(:*).abs < 2**61
        row['macro_operands'] = names.zip(values).to_h
        row['callee_abi'] = { 'source'=>'LONG2NUM((long)DAY_IN_SECONDS * SECOND_IN_NANOSECONDS)',
          'lowering'=>'ordinary_Integer_SSA_mul_NOT_captured_product', 'result'=>'int' }
      elsif [17,19].include?(row['order'])
        variable = row.fetch('ir_op').fetch(1)
        raise Refusal, 'original object-root callsite changed' unless text.strip == "rb_gc_register_mark_object(#{variable});"
        row['callee_abi'] = { 'source'=>'void rb_gc_register_mark_object(VALUE)',
          'lowering'=>'permanent_typed_root_snapshot_NOT_C_call',
          'argument'=>'managed SSA object value', 'effects'=>['VM_lifetime_strong_root'] }
        row['root'] = { 'kind'=>'permanent_OBJECT_VALUE_snapshot_NOT_variable_address',
          'key'=>"source_root_#{SOURCE_SHA}_#{start}", 'one_shot'=>true,
          'lifetime'=>'VM lifetime', 'mutable_binding'=>variable }
      elsif [20,21].include?(row['order'])
        variable, expression = row.fetch('ir_op')[1..2]
        raise Refusal, 'original static infinity expression changed' unless text.strip == "#{variable} = #{expression};"
        cpp = File.binread(File.join(File.dirname(profile.fetch('evidence_path')),'preprocessed.c'))
        raise Refusal, 'actual infinity macro expansion mismatch' unless cpp.include?("#{variable} = #{expression[0]}(__builtin_inff());")
        row['callee_abi'] = { 'source'=>text.strip, 'lowering'=>'original_native_static_double_expression', 'managed_allocation'=>false }
      end
      row
    end
  end

  # CORE supplies one callable per admitted effect. There is NO fallback emitter.
  # emitters[kind].call(record, block, operand_insts) -> result Inst or nil (void).
  # Effects 1..15 must really be admitted/emitted before the allocation/root.
  # Root callback receives the SSA object snapshot, NOT a C pointer / variable.
  # Only a fresh zero-argument entry may be filled; the caller owns its identity.
  def self.emit_first_root(entry:, profile:, emitters:)
    rows = records(profile: profile).take(17)
    raise Refusal, 'fresh pretyping source-effect entry required' unless entry.params.empty? && entry.ptypes.nil? && entry.rtype.nil? && entry.blocks.size == 1 && entry.entry.insts.empty? && entry.entry.phis.empty?
    rows.each { |r| raise Refusal, "missing CORE source-effect capability at order #{r['order']}: #{r['ir_op'][0]}" unless emitters[r['ir_op'][0]].respond_to?(:call) }
    bindings = {}
    origins = []
    block = entry.entry
    rows.each do |record|
      kind, binding, factory, literals = record.fetch('ir_op')
      operands = case kind
      when 'ir_managed_alloc'
        raise Refusal, 'first-root component supports only canonical Rational factory' unless factory == 'Rational.__private_new2'
        literals.map { block << Indus::Inst.new(:const,[_1]) }
      when 'ir_permanent_typed_root'
        [bindings.fetch(binding) { raise Refusal, 'root before source value definition' }]
      else []
      end
      before = block.insts.size
      value = emitters.fetch(kind).call(record, block, operands)
      raise Refusal, "effect emitted no SSA operation: #{kind}" if block.insts.size == before
      if %w[intern_id_slot intern_sym_slot ir_managed_alloc].include?(kind)
        raise Refusal, "source value missing at order #{record['order']}" unless value.is_a?(Indus::Inst) && value.block.equal?(block) && block.insts.include?(value)
        bindings[binding] = value
      end
      origins << { record: record, emitted_ids: block.insts[before..].map(&:id) }
    end
    zero = block << Indus::Inst.new(:const,[0])
    block << Indus::Inst.new(:ret,[zero]) # no managed value returned to probe caller
    { complete_init: false, executed_component_orders: [1,17], next_order: 18,
      feature_may_be_marked_loaded: false, source_origins: origins }
  rescue
    entry.entry.insts.clear if block
    raise
  end
end
