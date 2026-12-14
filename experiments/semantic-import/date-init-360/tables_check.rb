# Host/source checks only. No Indus/native-component execution or Date loading.
require_relative "tables"

profile = ARGV.fetch(0)
records = DateInit360SourceDetails.records(profile: profile)
checks = 0
check = ->(truth, label) { raise "FAIL: #{label}" unless truth; checks += 1 }
refuses = ->(label, &block) do
  begin
    block.call
  rescue DateInit360Import::Refusal
    checks += 1
  else
    raise "FAIL: did not refuse #{label}"
  end
end
check.call(records.size == 183 && records.map { _1.fetch("order") } == (1..183).to_a, "source order")
check.call(records.count { _1.key?("source_function") } == 149, "144 methods + 2 allocators + 3 Time methods")
aliases = records.select { _1.fetch("ir_op").first == "define_method_refusal" && %w[valid_civil? valid_date?].include?(_1.fetch("ir_op")[3]) }
check.call(aliases.size == 2 && aliases.map { _1.fetch("source_function").fetch("identity") }.uniq.size == 1, "actual C-function alias identity")

host = Object.new
host.define_singleton_method(:__host_ascii_new) { |bytes| String.new(bytes, encoding: Encoding::US_ASCII) }
operations = {
  new_string: ->(value) { "__host_ascii_new(#{value})" },
  freeze_string: ->(value) { "#{value}.freeze" },
  freeze_array: ->(value) { "#{value}.freeze" }
}
records[24, 4].each do |record|
  artifact = DateInit360Tables.helper(record, operations: operations)
  check.call(artifact.fetch(:source_only) && !artifact.fetch(:feature_may_be_marked_loaded), "not runtime/loaded proof")
  check.call(!artifact.fetch(:ruby).include?("o = [nil"), "no captured Array literal")
  host.singleton_class.class_eval(artifact.fetch(:ruby), "original-source-#{record.fetch('line')}")
  value = host.public_send(artifact.fetch(:name))
  second = host.public_send(artifact.fetch(:name))
  check.call(value == record.fetch("source_table").fetch("entries"), "source bytes/nulls/order")
  check.call(value.frozen? && !value.equal?(second), "fresh frozen outer Array")
  value.each_with_index do |element, i|
    next if element.nil?
    check.call(element.frozen? && element.encoding == Encoding::US_ASCII, "frozen US-ASCII element #{i}")
    check.call(!element.equal?(second[i]), "fresh managed constructor result #{i}")
  end
  begin
    value << "bad"
    raise "FAIL: mutable Array alias"
  rescue FrozenError
    checks += 1
  end
  begin
    value.compact.first << "bad"
    raise "FAIL: mutable String alias"
  rescue FrozenError
    checks += 1
  end
end
refuses.call("missing constructor") { DateInit360Tables.helper(records.fetch(24), operations: operations.reject { _1 == :new_string }) }
refuses.call("empty canonical expression") { DateInit360Tables.helper(records.fetch(24), operations: operations.merge(freeze_array: ->(_) { "" })) }
refuses.call("non-table effect") { DateInit360Tables.helper(records.fetch(28), operations: operations) }
refuses.call("extra C initializer expression") { DateInit360SourceDetails.parse_c_string_table('static const char *x[] = {"A" + 1};', "x", 1) }
refuses.call("C escape") { DateInit360SourceDetails.parse_c_string_table('static const char *x[] = {"A\\n"};', "x", 1) }
check.call(records[28, 2].map { _1.fetch("macro_value").fetch("value") } == [2299161, 2361222], "actual integer macro expansions")
check.call(records[30, 2].map { _1.fetch("macro_value").fetch("slot") } == %w[positive_inf negative_inf], "float macros retain original static-slot dependencies")
puts "HOST_SOURCE_ONLY: #{checks} checks passed; 183 records != 183 executed effects; feature_loaded=false"
