# Closed lowering of original mk_ary_of_str and its four source initializers.
# Generated Ruby is input to ordinary Lower/Types, never a host-created Date value.
require_relative "source_details"

module DateInit360Tables
  Refusal = DateInit360Import::Refusal
  CORE_OPERATIONS = {
    new_string: [:rb_usascii_str_new2, :permanent_usascii_string],
    freeze_string: [:rb_obj_freeze, :permanent_freeze_string],
    freeze_array: [:rb_ary_freeze, :permanent_freeze_string_array]
  }.transform_values(&:freeze).freeze

  def self.bind(registry)
    CORE_OPERATIONS.to_h do |role, (callee, operation)|
      key = :"source_#{DateInit360Import::SOURCE_SHA[0, 16]}_#{callee}"
      registry.managed_bind(key, operation: operation)
      [role, ->(value) { "__native_managed_call(#{key.inspect}, #{value})" }]
    end
  end

  # Operations are expressions supplied by the consumer after CORE admission:
  # new_string(bytes), freeze_string(value), freeze_array(value).
  # No default: today's lexical freeze / force_encoding are NOT sufficient.
  def self.helper(record, operations:)
    raise Refusal, "not an original source table operation" unless record.fetch("ir_op").first == "ir_managed_const_alloc"
    %i[new_string freeze_string freeze_array].each do |operation|
      raise Refusal, "missing canonical table operation #{operation}" unless operations[operation].respond_to?(:call)
    end
    table = record.fetch("source_table")
    entries = table.fetch("entries")
    raise Refusal, "table length mismatch" unless entries.size == record.fetch("ir_op").fetch(4)
    source = record.fetch("source")
    name = "__date_init_table_#{DateInit360Import::SOURCE_SHA[0, 16]}_#{source.fetch('offset')}"
    nulls = entries.each_index.select { entries[_1].nil? }
    # The original C table is static pointer data, not a managed Array literal.
    # Its known NULL entries lower to the original !a[i] branch condition.
    null_test = nulls.empty? ? "false" : nulls.map { "i == #{_1}" }.join(" || ")
    lookup = entries.each_with_index.filter_map do |entry, index|
      "when #{index} then #{entry.dump}" unless entry.nil?
    end.join("\n")
    expressions = {
      new_string: operations.fetch(:new_string).call("source_bytes"),
      freeze_string: operations.fetch(:freeze_string).call("e"),
      freeze_array: operations.fetch(:freeze_array).call("o")
    }
    expressions.each do |operation, expression|
      raise Refusal, "empty canonical expression #{operation}" unless expression.is_a?(String) && !expression.strip.empty?
    end
    ruby = <<~RUBY
      def #{name}
        o = []
        i = 0
        while i < #{entries.size}
          if #{null_test}
            e = nil
          else
            source_bytes = case i
            #{lookup}
            else
              raise "source table index outside original initializer"
            end
            e = #{expressions.fetch(:new_string)}
            #{expressions.fetch(:freeze_string)}
          end
          o << e
          i += 1
        end
        #{expressions.fetch(:freeze_array)}
        o
      end
    RUBY
    { name: name, ruby: ruby, order: record.fetch("order"), source: source,
      table_sha256: table.fetch("table_sha256"), helper_sha256: record.fetch("mk_ary_of_str").fetch("body_sha256"),
      source_only: true, feature_may_be_marked_loaded: false }
  end
end
