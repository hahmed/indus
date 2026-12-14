# Source-only enrichment adapted from cook-11 4e9f73d6; no execution claim.
# Admission and target authority remain DateInit360Import.records, not this metadata.
require_relative "import"

module DateInit360SourceDetails
  Refusal = DateInit360Import::Refusal
  SUPPORTED_IR_OPS = %w(
    native_ractor_safe intern_id_slot intern_sym_slot ir_managed_alloc
    ir_permanent_typed_root static_float_slot define_class include_module
    ir_managed_const_alloc define_const_macro define_alloc_refusal
    define_method_refusal undef_singleton_method reopen_core_method_refusal
  ).freeze
  module_function

  def records(profile:)
    path = profile.is_a?(String) ? profile : profile.fetch("evidence_path")
    actual = DateInit360Import.load_profile(path)
    enrich_records(DateInit360Import.records(profile: actual),
      source_path: File.join(__dir__, "vendor/date_core.c"), profile_path: path)
  end

  def verify_mk_ary_of_str_body(source)
    match = source.match(
      /mk_ary_of_str\s*\(\s*long\s+len\s*,\s*const\s+char\s*\*a\[\]\s*\)\s*\{(.*?)\n\}/m,
    )
    if match.nil?
      raise Refusal, "mk_ary_of_str definition missing in date_core.c"
    end

    body = match[1]
    required_fragments = [
      "rb_ary_new2(len)",
      "Qnil",
      "rb_usascii_str_new2(a[i])",
      "rb_obj_freeze(e)",
      "rb_ary_push(o, e)",
      "rb_ary_freeze(o)",
    ]
    required_fragments.each do |frag|
      unless body.include?(frag)
        raise Refusal, "mk_ary_of_str body missing expected effect: #{frag}"
      end
    end

    {
      "helper" => "mk_ary_of_str",
      "body_sha256" => Digest::SHA256.hexdigest(match[0]),
      "outer_array_frozen" => true,
      "non_nil_elements_frozen" => true,
      "element_encoding" => "US-ASCII",
      "null_element_value" => "nil",
    }.freeze
  end

  def parse_c_string_table(source, table_name, expected_len)
    pattern = /static\s+const\s+char\s*\*#{Regexp.escape(table_name)}\[\]\s*=\s*\{(.*?)\};/m
    match = source.match(pattern)
    if match.nil?
      raise Refusal, "C string table #{table_name} not found in date_core.c"
    end

    raw_body = match[1].gsub(%r{/\*.*?\*/}m, "").gsub(%r{//.*$}, "")
    tokens = raw_body.scan(/NULL|"(?:[^"\\]|\\.)*"/)
    residue = raw_body.gsub(/NULL|"(?:[^"\\]|\\.)*"/, "").gsub(/[,\s]/, "")
    raise Refusal, "unsupported C table initializer tokens" unless residue.empty?
    raise Refusal, "C table escape unsupported" if tokens.any? { _1.include?("\\") }
    if tokens.size != expected_len
      raise Refusal, "C string table #{table_name} length mismatch: expected #{expected_len}, got #{tokens.size}"
    end

    entries = tokens.map do |tok|
      if tok == "NULL"
        nil
      else
        str = JSON.parse(tok)
        unless str.ascii_only?
          raise Refusal, "non-ASCII entry in #{table_name}: #{str.inspect}"
        end
        str.encode(Encoding::US_ASCII).freeze
      end
    end

    {
      "table" => table_name,
      "length" => expected_len,
      "table_sha256" => Digest::SHA256.hexdigest(match[0]),
      "entries" => entries.freeze,
    }.freeze
  end

  def enrich_records(records, source_path:, profile_path:)
    source = File.binread(source_path)
    raise Refusal, "Date source changed" unless Digest::SHA256.hexdigest(source) == DateInit360Import::SOURCE_SHA
    cpp = File.binread(File.join(File.dirname(profile_path), "preprocessed.c"))
    mk_ary_meta = verify_mk_ary_of_str_body(source)

    records.map do |original|
      row = Marshal.load(Marshal.dump(original))
      kind = row.fetch("ir_op").fetch(0)
      unless SUPPORTED_IR_OPS.include?(kind)
        raise Refusal, "unsupported ir_op kind at order #{row['order']}: #{kind}"
      end

      stmt = row.fetch("source").fetch("statement").strip
      case kind
      when "define_class"
        enrich_define_class(row, stmt)
      when "include_module"
        enrich_include_module(row, stmt)
      when "ir_managed_const_alloc"
        enrich_managed_const_alloc(row, stmt, source, mk_ary_meta)
      when "define_const_macro"
        enrich_define_const_macro(row, stmt, source, cpp)
      when "define_alloc_refusal"
        enrich_define_alloc_refusal(row, stmt)
      when "define_method_refusal"
        enrich_define_method_refusal(row, stmt)
      when "undef_singleton_method"
        enrich_undef_singleton_method(row, stmt)
      when "reopen_core_method_refusal"
        enrich_reopen_core_method_refusal(row, stmt)
      end

      if %w[define_method_refusal define_alloc_refusal reopen_core_method_refusal].include?(kind)
        op = row.fetch("ir_op")
        function = case kind
        when "define_method_refusal" then op.fetch(4)
        when "define_alloc_refusal" then op.fetch(2)
        else op.fetch(3)
        end
        definitions = source.scan(/^#{Regexp.escape(function)}\s*\(([^;{}]*?)\)\s*\{/m)
        raise Refusal, "source function definition ambiguous/missing: #{function}" unless definitions.size == 1
        signature = definitions.first.first.gsub(/\s+/, " ").strip
        row["source_function"] = {
          "name" => function, "parameters" => signature,
          "identity" => "#{DateInit360Import::SOURCE_SHA}:#{function}:#{Digest::SHA256.hexdigest(signature)}",
          "body_available" => false, "native_execution_claim" => false
        }
      end
      row
    end
  end

  def enrich_define_class(row, stmt)
    _, name, parent = row.fetch("ir_op")
    unless stmt.include?("rb_define_class") && stmt.include?("\"#{name.split('::').last}\"")
      raise Refusal, "define_class source mismatch at order #{row['order']}: #{stmt}"
    end

    row["callee_abi"] = {
      "source" => stmt,
      "lowering" => "class_declaration_pretyping_IR",
      "class_name" => name,
      "superclass" => parent,
      "effects" => ["class_definition"],
    }
  end

  def enrich_include_module(row, stmt)
    _, target, mod = row.fetch("ir_op")
    unless stmt.include?("rb_include_module") && stmt.include?("rb_m#{mod}")
      raise Refusal, "include_module source mismatch at order #{row['order']}: #{stmt}"
    end

    row["callee_abi"] = {
      "source" => stmt,
      "lowering" => "include_module_pretyping_IR",
      "target_class" => target,
      "module_name" => mod,
      "effects" => ["module_inclusion"],
    }
  end

  def enrich_managed_const_alloc(row, stmt, source, mk_ary_meta)
    _, owner, const_name, helper, len, table_name = row.fetch("ir_op")
    unless helper == "mk_ary_of_str"
      raise Refusal, "unsupported managed const helper at order #{row['order']}: #{helper}"
    end
    unless stmt.include?("rb_define_const") && stmt.include?("\"#{const_name}\"") &&
           stmt.include?("mk_ary_of_str(#{len}, #{table_name})")
      raise Refusal, "ir_managed_const_alloc source mismatch at order #{row['order']}: #{stmt}"
    end

    table_meta = parse_c_string_table(source, table_name, len)
    row["mk_ary_of_str"] = mk_ary_meta
    row["source_table"] = table_meta
    row["callee_abi"] = {
      "source" => stmt,
      "lowering" => "managed_SSA_usascii_frozen_array_builder_NOT_captured_constant",
      "owner_class" => owner,
      "const_name" => const_name,
      "required_core_ops" => %w(
        ary_new_empty
        str_new_usascii_frozen
        ary_push
        ary_freeze
        const_set
      ),
      "effects" => %w(managed_allocation freeze_array freeze_elements const_definition),
    }
  end

  def enrich_define_const_macro(row, stmt, source, cpp)
    _, owner, const_name, macro_kind, expr = row.fetch("ir_op")
    unless stmt.include?("rb_define_const") && stmt.include?("\"#{const_name}\"") && stmt.include?(expr)
      raise Refusal, "define_const_macro source mismatch at order #{row['order']}: #{stmt}"
    end

    if macro_kind == "macro_int"
      m = expr.match(/\AINT2FIX\(([A-Z_][A-Z0-9_]*)\)\z/)
      raise Refusal, "unexpected macro_int expr: #{expr}" unless m

      macro_name = m[1]
      defs = source.scan(/^#define\s+#{Regexp.escape(macro_name)}\s+(-?\d+)\b/).flatten
      raise Refusal, "ambiguous/missing integer macro #{macro_name}" unless defs.size == 1

      int_val = Integer(defs.first, 10)
      unless cpp.match?(/rb_define_const\([^,]+,\s*"#{Regexp.escape(const_name)}"[^;]*#{int_val}/)
        raise Refusal, "preprocessed macro_int mismatch for #{const_name}"
      end

      row["macro_value"] = { "macro" => macro_name, "kind" => "int", "value" => int_val }
      row["callee_abi"] = {
        "source" => stmt,
        "lowering" => "ordinary_Integer_const_set",
        "owner_class" => owner,
        "const_name" => const_name,
        "result" => "int",
      }
    elsif macro_kind == "macro_float"
      m = expr.match(/\ADBL2NUM\(([A-Z_][A-Z0-9_]*)\)\z/)
      raise Refusal, "unexpected macro_float expr: #{expr}" unless m

      macro_name = m[1]
      defs = source.scan(/^#define\s+#{Regexp.escape(macro_name)}\s+([A-Za-z_]\w*)\b/).flatten
      raise Refusal, "ambiguous/missing float macro #{macro_name}" unless defs.size == 1

      slot_name = defs.first
      unless cpp.match?(/rb_define_const\([^,]+,\s*"#{Regexp.escape(const_name)}"\s*,\s*rb_float_new\(#{Regexp.escape(slot_name)}\)\)/)
        raise Refusal, "preprocessed macro_float mismatch for #{const_name}"
      end

      row["macro_value"] = { "macro" => macro_name, "kind" => "float_slot", "slot" => slot_name }
      row["callee_abi"] = {
        "source" => stmt,
        "lowering" => "float_const_set_from_static_float_slot",
        "owner_class" => owner,
        "const_name" => const_name,
        "source_slot" => slot_name,
        "result" => "float",
      }
    else
      raise Refusal, "unsupported define_const_macro kind: #{macro_kind}"
    end
  end

  def enrich_define_alloc_refusal(row, stmt)
    _, klass, alloc_fn, policy = row.fetch("ir_op")
    unless stmt.include?("rb_define_alloc_func") && stmt.include?(alloc_fn)
      raise Refusal, "define_alloc_refusal source mismatch at order #{row['order']}: #{stmt}"
    end
    unless policy["install_unavailable_allocation_contract"] == true && policy["skip_allowed"] == false
      raise Refusal, "allocator refusal policy weakened at order #{row['order']}"
    end

    row["callee_abi"] = {
      "source" => stmt,
      "lowering" => "unavailable_allocation_contract_NOT_skipped",
      "owner_class" => klass,
      "c_allocator" => alloc_fn,
      "skip_allowed" => false,
    }
  end

  def enrich_define_method_refusal(row, stmt)
    _, visibility_kind, owner, ruby_name, c_fn, arity = row.fetch("ir_op")
    expected_call = case visibility_kind
    when "method" then "rb_define_method"
    when "singleton_method" then "rb_define_singleton_method"
    when "private_method" then "rb_define_private_method"
    else
      raise Refusal, "unknown method visibility kind: #{visibility_kind}"
    end

    unless stmt.include?(expected_call) && stmt.include?("\"#{ruby_name}\"") && stmt.include?(c_fn)
      raise Refusal, "define_method_refusal source mismatch at order #{row['order']}: #{stmt}"
    end

    row["callee_abi"] = {
      "source" => stmt,
      "lowering" => "deferred_method_refusal_stub",
      "visibility" => visibility_kind,
      "owner_class" => owner,
      "ruby_name" => ruby_name,
      "c_function" => c_fn,
      "arity" => arity,
    }
  end

  def enrich_undef_singleton_method(row, stmt)
    _, target, ruby_name = row.fetch("ir_op")
    unless stmt.include?("rb_undef_method") && stmt.include?("\"#{ruby_name}\"")
      raise Refusal, "undef_singleton_method source mismatch at order #{row['order']}: #{stmt}"
    end

    row["callee_abi"] = {
      "source" => stmt,
      "lowering" => "singleton_method_undef_pretyping_IR",
      "target" => target,
      "ruby_name" => ruby_name,
      "effects" => ["singleton_method_undef"],
    }
  end

  def enrich_reopen_core_method_refusal(row, stmt)
    _, owner, ruby_name, c_fn, arity = row.fetch("ir_op")
    unless owner == "Time" && stmt.include?("rb_define_method(rb_cTime") &&
           stmt.include?("\"#{ruby_name}\"") && stmt.include?(c_fn)
      raise Refusal, "reopen_core_method_refusal source mismatch at order #{row['order']}: #{stmt}"
    end

    row["callee_abi"] = {
      "source" => stmt,
      "lowering" => "core_class_reopening_refusal_stub",
      "core_class" => owner,
      "ruby_name" => ruby_name,
      "c_function" => c_fn,
      "arity" => arity,
      "effects" => ["core_class_reopening"],
    }
  end

end
