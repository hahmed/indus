# Source/SSA-boundary checks ONLY; no fake Rational backend / execution success.
require 'json'
require 'fileutils'
require_relative '../../../lib/indus'
require_relative 'import'
profile = ARGV.fetch(0)
out = File.expand_path(ARGV.fetch(1))
raise 'fresh output required' if File.exist?(out)
FileUtils.mkdir_p(out)
rows = DateInitImport.records(profile: profile)
raise 'active operations dropped' unless rows.size == 183 && rows.map { _1['order'] } == (1..183).to_a
raise 'first 23 raw preclass ledger lost' unless JSON.parse(File.read(File.join(__dir__,'effects.json'))).fetch('effects').size == 23
raise 'preclass order changed' unless rows[15]['ir_op'] == ['ir_managed_alloc','half_days_in_day','Rational.__private_new2',[1,2]] && rows[16]['ir_op'] == ['ir_permanent_typed_root','half_days_in_day'] && rows[21]['ir_op'] == ['define_class','Date','Object']
allocators = rows.select { _1['ir_op'][0] == 'define_alloc_refusal' }
raise 'allocator registration discarded' unless allocators.size == 2 && allocators.all? { _1['ir_op'].last == { 'install_unavailable_allocation_contract'=>true,'skip_allowed'=>false } }
entry = Indus::Func.new(:private_source_effect_entry,0)
begin
  DateInitImport.emit_first_root(entry: entry,profile: profile,emitters: {})
  raise 'missing capability accepted'
rescue DateInitImport::Refusal => error
  raise unless error.message == 'missing CORE source-effect capability at order 1: native_ractor_safe'
  raise 'partial SSA leaked' unless entry.all.empty?
  File.write(File.join(out,'current-blocker.txt'), error.message+"\nCORE canonical Rational factory and permanent-object-root emitters also required; no execution occurred.\n")
end
File.write(File.join(out,'first-root-records.json'),JSON.pretty_generate(rows.take(17)))
File.write(File.join(out,'all-source-records.json'),JSON.pretty_generate(rows))
puts 'SOURCE_SSA_BOUNDARY_VERIFIED_183_ops_NO_EXECUTION'
puts 'CORE_EMITTERS_REQUIRED_NO_FAKE_BACKEND'
