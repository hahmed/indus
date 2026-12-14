# Independent CRuby-oracle verification for original-source Date runtime (V2).
# Tests pinned 3.5.1 baseline OR pinned 3.6.0 Fizzy target separately.
require "json"
require "digest"
require "fileutils"
require "open3"
require_relative "../date-init/execution"
require_relative "adapter"

DateInitExecution.assert_lease

compiler, prepared, out = ARGV.first(3).map { _1 && File.expand_path(_1) }
raise "usage: run.rb <compiler-root> <prepared-runtime-dir> <fresh-output-dir>" unless compiler && prepared && out
raise "fresh output required" if File.exist?(out)

require File.join(compiler, "lib/indus")

PROBE = <<~'RUBY'
  def report(label, date)
    puts "#{label}:#{date.year}/#{date.month}/#{date.mon}/#{date.day}/#{date.mday}"
  end

  report("default", Date.new)
  report("allocate", Date.allocate)
  report("y1", Date.new(2024))
  report("y2", Date.new(2024, 2))
  report("leap2024", Date.new(2024, 2, 29))
  report("leap2000", Date.new(2000, 2, 29))
  report("civil2024", Date.civil(2024, 2, 29))
  report("neg_leap", Date.new(2024, -11, -1))
  report("neg_common", Date.new(2023, -11, -1))
  report("italy_before", Date.new(1582, 10, 4))
  report("italy_after", Date.new(1582, 10, 15))
  report("julian_1582", Date.new(1582, 10, 5, Date::JULIAN))
  report("gregorian_1582", Date.new(1582, 10, 5, Date::GREGORIAN))
  report("england_before", Date.new(1752, 9, 2, Date::ENGLAND))
  report("england_after", Date.new(1752, 9, 14, Date::ENGLAND))
  report("julian_1900_leap", Date.new(1900, 2, 29, Date::JULIAN))

  class SubDate < Date; end
  report("subclass", SubDate.new(2024, 2, 29))
  report("subclass_civil", SubDate.civil(2024, 2, 29))

  # Subclass overriding mon/mday must NOT hijack month/day aliases (CRuby parity).
  class OverrideAccessors < Date
    def mon = 99
    def mday = 88
  end
  oa = OverrideAccessors.new(2024, 2, 29)
  puts "override_accessors:#{oa.year}/#{oa.month}/#{oa.mon}/#{oa.day}/#{oa.mday}"

  # Subclass overriding self.new and initialize must NOT hijack Date.civil (CRuby parity).
  class OverrideNewInit < Date
    def self.new(*args) = :custom_new
    def initialize(only_one)
      @only_one = only_one
    end
  end
  puts "override_new:#{OverrideNewInit.new(1, 2, 3)}"
  oc = OverrideNewInit.civil(2024, 2, 29)
  puts "override_civil:#{oc.class.name}:#{oc.year}/#{oc.month}/#{oc.day}"

  [
    [2023, 2, 29, Date::ITALY],
    [1900, 2, 29, Date::ITALY],
    [2024, 13, 1, Date::ITALY],
    [2024, 0, 1, Date::ITALY],
    [2024, 1, 0, Date::ITALY],
    [2024, 1, 32, Date::ITALY],
    [1582, 10, 5, Date::ITALY],
    [1752, 9, 3, Date::ENGLAND],
  ].each do |row|
    begin
      Date.new(row[0], row[1], row[2], row[3])
      puts "UNEXPECTED_OK"
    rescue Date::Error => error
      puts "ERR:#{error.class}:#{error.message}"
    end
  end

  begin
    Date.new(2024, 1, 1, Date::ITALY, 1)
    puts "UNEXPECTED_OK"
  rescue ArgumentError => error
    puts "ARG:#{error.class}:#{error.message}"
  end

  begin
    Date.new("2024")
    puts "UNEXPECTED_OK"
  rescue TypeError => error
    puts "TYPE_Y:#{error.class}:#{error.message}"
  end

  begin
    Date.new(2024, "2")
    puts "UNEXPECTED_OK"
  rescue TypeError => error
    puts "TYPE_M:#{error.class}:#{error.message}"
  end

  begin
    Date.new(2024, 2, "29")
    puts "UNEXPECTED_OK"
  rescue TypeError => error
    puts "TYPE_D:#{error.class}:#{error.message}"
  end

  begin
    Date.new(2024, 2, 29, "bad")
    puts "UNEXPECTED_OK"
  rescue TypeError => error
    puts "TYPE_S:#{error.class}"
  end

  # GC stress: 2000 allocations across GC cycles with live anchor verification.
  anchor = Date.new(2024, 2, 29)
  i = 0
  checksum = 0
  while i < 2000
    day = (i % 28) + 1
    mon = (i % 12) + 1
    current = Date.new(2024, mon, day)
    checksum += current.year + current.month + current.day
    GC.start if i % 250 == 0
    i += 1
  end
  GC.start
  raise "anchor corrupted" unless anchor.year == 2024 && anchor.month == 2 && anchor.day == 29
  raise "reflection leaked" unless anchor.instance_variables.empty?
  raise "internal init leaked public" if anchor.respond_to?(:__native_init_date_civil)
  puts "GC_CHECKSUM:#{checksum}"
RUBY

registry = Indus::Native::Registry.new
manifest = DateRuntime.install(registry, prepared: prepared)
version = manifest.fetch("target_version")

# Verify independent CRuby oracle for the exact pinned gem version.
oracle_script = "gem 'date', '= #{version}'; require 'date'\n#{PROBE}"
cruby_stdout, cruby_stderr, cruby_status = Open3.capture3(RbConfig.ruby, "-e", oracle_script)
raise "CRuby oracle failed:\n#{cruby_stderr}" unless cruby_status.success?

bootstrap = <<~RUBY
  class Date
    class Error < ArgumentError; end
    ITALY = 2299161
    ENGLAND = 2361222
    JULIAN = Float::INFINITY
    GREGORIAN = -Float::INFINITY
  end
  #{DateRuntime::DATE_CLASS_BODY}
  class DateTime < Date; end
RUBY

registry.imported_class(:DateTime)
registry.unavailable_allocator(:datetime_alloc, owner: :DateTime,
  source_function: :d_lite_s_alloc_complex, callback_key: :dr_open)

program = "#{bootstrap}\n#{PROBE}\n0\n"
unit = Indus.compile(program, native: registry)

date_class = unit.lower.classes.fetch(:Date)
%i[date_w0 date_w1 date_w2].each do |word|
  type = Indus::Types.ivar_type(:Date, date_class.native_words.fetch(word))
  raise "Date native word #{word} is not :int (#{type.inspect})" unless type == :int
end

FileUtils.mkdir_p(out)
indus_stdout = ""
indus_stderr = ""
out_r, out_w = IO.pipe
err_r, err_w = IO.pipe
saved_out = $stdout.dup
saved_err = $stderr.dup
begin
  $stdout.reopen(out_w)
  $stderr.reopen(err_w)
  out_w.close
  err_w.close
  out_thread = Thread.new { out_r.read }
  err_thread = Thread.new { err_r.read }
  exit_val = Indus::Metal.run(unit)
ensure
  $stdout.flush
  $stderr.flush
  $stdout.reopen(saved_out)
  $stderr.reopen(saved_err)
  saved_out.close
  saved_err.close
  indus_stdout = out_thread.value
  indus_stderr = err_thread.value
  out_r.close
  err_r.close
end

raise "Indus run returned #{exit_val.inspect}" unless exit_val == 0
File.write(File.join(out, "cruby.stdout"), cruby_stdout)
File.write(File.join(out, "indus.stdout"), indus_stdout)
File.write(File.join(out, "indus.stderr"), indus_stderr)

unless indus_stdout == cruby_stdout
  raise "CRuby oracle mismatch!\n--- CRuby ---\n#{cruby_stdout}\n--- Indus ---\n#{indus_stdout}"
end
unless indus_stderr.include?("date-runtime: opens=1 closes=1")
  raise "Missing deterministic cleanup proof in stderr: #{indus_stderr.inspect}"
end

refusal_results = {}

# 1) Compile-time refusal for DateTime.new (unavailable_allocator).
dt_reg = Indus::Native::Registry.new
DateRuntime.install(dt_reg, prepared: prepared)
dt_reg.imported_class(:DateTime)
dt_reg.unavailable_allocator(:datetime_alloc, owner: :DateTime,
  source_function: :d_lite_s_alloc_complex, callback_key: :dr_open)
dt_err = begin
  Indus.compile("#{bootstrap}\nDateTime.new(2024, 2, 29)\n0\n", native: dt_reg)
  nil
rescue Indus::RequireError => e
  e
end
raise "Expected compile-time refusal for DateTime.new" unless dt_err && /d_lite_s_alloc_complex/.match?(dt_err.message)
refusal_results[:datetime_new] = dt_err.message

# 2) Compile-time refusal for user-forged empty inline allocator.
forged_reg = Indus::Native::Registry.new
DateRuntime.install(forged_reg, prepared: prepared)
forged_src = <<~RUBY
  class Date
    private
    def __native_allocate_date
    end
    def initialize(y = -4712); end
  end
  Date.new(2024)
RUBY
forged_err = begin
  Indus.compile(forged_src, native: forged_reg)
  nil
rescue Indus::Native::Error => e
  e
end
raise "Expected compile-time refusal for forged inline allocator" unless forged_err && /native inline allocation stage replaced/.match?(forged_err.message)
refusal_results[:forged_inline_allocator] = forged_err.message

# 2b) Compile-time refusals for sealed inline helper overrides, external __send__, alias, and self.allocate overrides.
sealed_compile_refusals = {
  subclass_helper_override: [
    "class BadSub < Date; def __native_init_date_civil(*a); end; end; BadSub.civil(2024, 2, 29)",
    /native inline helper overridden in subclass/,
  ],
  external_send_helper: [
    "d = Date.new(2024, 2, 29); d.__send__(:__native_init_date_civil, 2099, 1, 1, Date::ITALY)",
    /sealed inline native helper cannot be invoked/,
  ],
  alias_sealed_helper: [
    "class BadAlias < Date; alias hack __native_init_date_civil; end; BadAlias.new(2024, 2, 29)",
    /native inline helper alias is unsupported/,
  ],
  subclass_allocate_override: [
    "class BadAlloc < Date; def self.allocate; nil; end; end; BadAlloc.civil(2024, 2, 29)",
    /native inline class allocate override is unsupported/,
  ],
  subclass_user_civil_caller: [
    "class EvilSub < Date; def self.civil(a); a.__send__(:__native_init_date_civil, 2099, 1, 1, Date::ITALY); a; end; end; EvilSub.civil(Date.new(2024, 2, 29))",
    /sealed inline native helper cannot be invoked/,
  ],
  reopened_date_civil_caller: [
    "class Date; def self.civil(a); a.__send__(:__native_init_date_civil, 2099, 1, 1, Date::ITALY); a; end; end; Date.civil(Date.new(2024, 2, 29))",
    /native inline factory redefined|sealed inline native helper cannot be invoked/,
  ],
  reopened_date_initialize_caller: [
    "class Date; def initialize(a); a.__send__(:__native_init_date_civil, 2099, 1, 1, Date::ITALY); end; end; Date.new(Date.new(2024, 2, 29))",
    /sealed inline native helper cannot be invoked|method mutation is unsupported/,
  ],
  other_singleton_factory_caller: [
    "class Date; def self.evil_factory(a); a.__send__(:__native_init_date_civil, 2099, 1, 1, Date::ITALY); a; end; end; Date.evil_factory(Date.new(2024, 2, 29))",
    /sealed inline native helper cannot be invoked/,
  ],
}
sealed_compile_refusals.each do |name, (snippet, pattern)|
  reg = Indus::Native::Registry.new
  DateRuntime.install(reg, prepared: prepared)
  err = begin
    Indus.compile("#{bootstrap}\n#{snippet}\n0\n", native: reg)
    nil
  rescue Indus::Native::Error => e
    e
  end
  raise "Expected Indus::Native::Error for #{name}, got #{err.inspect}" unless err && pattern.match?(err.message)
  refusal_results[name] = err.message
end

# 2c) Dynamic send(var, ...) cannot reach sealed inline helper (excluded from dsend; never mutates native words).
dyn_src = <<~RUBY
  #{bootstrap}
  d = Date.new(2024, 2, 29)
  name = "__native_init_date_civil"
  begin
    d.__send__(name, 2099, 1, 1, Date::ITALY)
    puts "UNEXPECTED_OK:\#{d.year}"
  rescue NoMethodError
    raise "mutated" unless d.year == 2024 && d.month == 2 && d.day == 29
    puts "NOMETHOD_UNCHANGED"
  end
  0
RUBY
dyn_child = <<~RUBY
  require #{File.join(compiler, "lib/indus").inspect}
  require #{File.expand_path("adapter", __dir__).inspect}
  reg = Indus::Native::Registry.new
  DateRuntime.install(reg, prepared: #{prepared.inspect})
  Indus::Metal.run(Indus.compile(#{dyn_src.inspect}, native: reg))
RUBY
d_out, d_err, d_status = Open3.capture3(RbConfig.ruby, "-e", dyn_child)
unless (d_status.success? && d_out.strip == "NOMETHOD_UNCHANGED") || (!d_status.success? && d_out.empty?)
  raise "dynamic send reached sealed helper: status=#{d_status.inspect} out=#{d_out.inspect} err=#{d_err.inspect}"
end
refusal_results[:dynamic_send_sealed_helper] = d_status.success? ? "NoMethodError(excluded from dsend)" : "unmatched_dsend_trap(excluded from dsend)"

# 3) Uncatchable fatal refusals for legal-in-CRuby out-of-domain inputs (rescue Exception cannot catch; root cleanup runs).
runtime_refusals = {
  out_of_domain_year: ["Date.new(600000, 1, 1)", /out-of-domain astronomical year/],
  non_integer_numeric: ["Date.new(2024.5, 1, 1)", /non-fixnum Numeric/],
  invalid_start_warning: ["Date.new(2024, 1, 1, 100)", /invalid start warning/],
  huge_float_start: ["Date.new(2024, 1, 1, 1.0e30)", /invalid start warning/],
  bignum_year: ["Date.new(100000000000000000000, 1, 1)", /out-of-domain year/],
}
runtime_refusals.each do |name, (snippet, pattern)|
  check_src = <<~RUBY
    #{bootstrap}
    begin
      #{snippet}
      puts "UNEXPECTED_OK"
    rescue Exception => error
      puts "CAUGHT:\#{error.class}:\#{error.message}"
    end
    0
  RUBY
  child_script = <<~RUBY
    require #{File.join(compiler, "lib/indus").inspect}
    require #{File.expand_path("adapter", __dir__).inspect}
    reg = Indus::Native::Registry.new
    DateRuntime.install(reg, prepared: #{prepared.inspect})
    Indus::Metal.run(Indus.compile(#{check_src.inspect}, native: reg))
  RUBY
  c_out, c_err, c_status = Open3.capture3(RbConfig.ruby, "-e", child_script)
  if c_status.success? || !c_out.empty? || !pattern.match?(c_err) || !c_err.include?("date-runtime: opens=1 closes=1")
    raise "Expected uncatchable fatal refusal with cleanup for #{name}: status=#{c_status.exitstatus} out=#{c_out.inspect} err=#{c_err.inspect}"
  end
  refusal_results[name] = "FATAL_UNCATCHABLE(#{pattern.source}, opens=1 closes=1)"
end

result = {
  role: manifest.fetch("role"),
  target_version: version,
  target_label: manifest.fetch("target_label"),
  source_sha256: manifest.fetch("source_sha256"),
  profile_sha256: manifest.fetch("profile_sha256"),
  ruby: RUBY_DESCRIPTION,
  heap_mb: ENV["INDUS_HEAP_MB"] || "default",
  cruby_stdout_sha256: Digest::SHA256.hexdigest(cruby_stdout),
  indus_stdout_sha256: Digest::SHA256.hexdigest(indus_stdout),
  cruby_match: true,
  cleanup_stderr: indus_stderr.strip,
  refusals: refusal_results,
}
File.write(File.join(out, "result.json"), JSON.pretty_generate(result))
puts "PASS date-runtime v2 version=#{version} heap=#{result[:heap_mb]} stdout_sha=#{result[:indus_stdout_sha256][0, 12]} cleanup=#{result[:cleanup_stderr]}"
