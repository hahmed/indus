# Narrow composition entry for the existing bootstrap's Native::Registry.
# Source is the sealed, independently accepted all183 initializer, not captured
# Date objects/constants or a replacement algorithm. No compilation/preparation
# runs inside the application. This does not grant Date instance computation.
require "json"
require "digest"
require_relative "tables"
require_relative "bindings"

module DateInit360Component
  INITIALIZER_SHA = "2bdbfd637d6d88a0a5d0ec42f15c528e0b10de6cb7a671ffc04a990e075cf649"
  WRAPPER_SHA = "bf297ff994ba4dc9e282611a18090516f757d252f6a9b52be44638a86bd34bd9"

  def self.install(registry, scalar:, bindings:, accepted:)
    scalar, bindings, accepted = [scalar, bindings, accepted].map { File.expand_path(_1) }
    initializer = File.join(accepted, "source-date-core.rb")
    raise "unaccepted Date initializer" unless Digest::SHA256.file(initializer).hexdigest == INITIALIZER_SHA
    runtime = JSON.parse(File.read(File.join(accepted, "runtime.json")))
    raise "Date require not accepted" unless runtime.fetch("role") == "LITERAL_ORIGINAL_REQUIRE_DATE_AND_WRAPPER_COMPLETED_CRUBY_MATCH" && runtime.fetch("through_original_order") == 183 && runtime.fetch("feature_may_be_marked_loaded")
    raise "incomplete Date parent command" unless File.read(File.join(accepted, "exit-status")).strip == "0"
    vendor = File.join(__dir__, "vendor")
    raise "Date wrapper changed" unless Digest::SHA256.file(File.join(vendor, "date.rb")).hexdigest == WRAPPER_SHA
    manifest = JSON.parse(File.read(File.join(scalar, "prefix.json")))
    manifest.fetch("inputs").each { |path, sha| raise "Date scalar producer changed" unless Digest::SHA256.file(File.join(__dir__, path)).hexdigest == sha }
    raise "Date scalar profile changed" unless Digest::SHA256.file(manifest.fetch("profile_path")).hexdigest == manifest.fetch("profile_sha256")
    raise "Date scalar image changed" unless Digest::SHA256.file(File.join(scalar, "prefix.dylib")).hexdigest == manifest.fetch("library_sha256")
    raise "Date scalar generated source changed" unless Digest::SHA256.file(File.join(scalar, "prefix.c")).hexdigest == manifest.fetch("generated_c_sha256")
    raise "Date static Float transport absent" unless manifest.fetch("scalar_float_transport") == "native_static_double_memcpy_uint64_then_SSA_ffrom"
    records = DateInit360SourceDetails.records(profile: manifest.fetch("profile_path"))
    library = Indus::Native::Library.new(File.join(scalar, "prefix.dylib"))
    {
      open: [[], :pointer], close: [[:pointer], :void], config: [[:pointer, :size_t, :size_t], :size_t],
      execute: [[:pointer], :size_t], verify: [[:pointer, :size_t, :size_t], :size_t],
      count: [[:pointer], :size_t], floats: [[:pointer], :size_t], float_ready: [[:pointer], :size_t],
      float_bits: [[:pointer, :size_t], :size_t]
    }.each do |name, (arguments, result)|
      registry.bind(:"dp_#{name}", library: library, symbol: "dp_#{name}", arguments: arguments, result: result)
    end
    registry.root(:date_source_prefix, allocate: :dp_open, release: :dp_close)
    registry.managed_bind(:rb_rational_new2, operation: :rational_new2)
    registry.permanent_root(records.fetch(16).fetch("root").fetch("key").to_sym, type: :Rational)
    registry.permanent_root(records.fetch(18).fetch("root").fetch("key").to_sym, type: :int)
    registry.imported_class(:Date)
    native = DateInit360Bindings.new(registry: registry, prepared: bindings, profile_sha: manifest.fetch("profile_sha256"), records: records, through: 183)
    DateInit360Tables.bind(registry)
    records.select { _1.fetch("order").between?(25, 32) }.each do |row|
      op = row.fetch("ir_op")
      raise "unexpected Date source constant" unless %w[ir_managed_const_alloc define_const_macro].include?(op.first)
      type = op.first == "ir_managed_const_alloc" ? [:arr, :str] : row.fetch("macro_value").fetch("kind") == "int" ? :int : :float
      key = :"source_const_#{DateInit360Import::SOURCE_SHA}_#{row.fetch('source').fetch('offset')}"
      registry.managed_const(op.fetch(1).to_sym, op.fetch(2).to_sym, key: key, type: type)
    end
    registry.feature("date_core.so", path: initializer)
    registry.feature_alias("date_core", of: "date_core.so")
    {initializer: initializer, initializer_sha256: INITIALIZER_SHA, vendor_load_path: vendor,
      wrapper_sha256: WRAPPER_SHA, native_bindings: native, scalar_manifest: manifest,
      role: "EXPERIMENT_PINNED_ALL183_SOURCE_INIT_NOT_DATE_INSTANCE_COMPUTATION"}
  end
end
