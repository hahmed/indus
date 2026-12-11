# Composition smoke for the existing-registry Date installer, not a new loader.
require "json"
require "digest"
require "fileutils"
require_relative "execution"
require_relative "component"
DateInitExecution.assert_lease
gem "prism", "=1.8.2"
compiler, scalar, bindings, accepted, output = ARGV.map { File.expand_path(_1) }
raise "fresh component smoke output required" unless output && !File.exist?(output)
snapshot = -> { Dir[File.join(compiler, "lib/**/*.{rb,s}")].sort.to_h { [_1.delete_prefix(compiler + "/"), Digest::SHA256.file(_1).hexdigest] } }
before = snapshot.call
require File.join(compiler, "lib/indus")
registry = Indus::Native::Registry.new
component = DateInitComponent.install(registry, scalar: scalar, bindings: bindings, accepted: accepted)
ENV["INDUS_LOAD_PATH"] = component.fetch(:vendor_load_path)
source = File.read(File.join(accepted, "program.rb"))
FileUtils.mkdir_p(output)
File.write(File.join(output, "program.rb"), source)
File.write(File.join(output, "consumer-core.json"), JSON.pretty_generate(before))
%w[component.rb component_run.rb].each { FileUtils.cp(File.join(__dir__, _1), File.join(output, _1)) }
unit = Indus.compile(source, file: File.join(output, "program.rb"), native: registry)
File.write(File.join(output, "program.ir"), unit.funcs.map(&:dump).join("\n"))
File.binwrite(File.join(output, "program.bin"), unit.code)
raise "core changed" unless snapshot.call == before
component.fetch(:native_bindings).audit(unit)
STDOUT.flush
saved = STDOUT.dup
begin
  STDOUT.reopen(File.join(output, "indus.stdout"), "w")
  raise "Date component status" unless Indus::Metal.run(unit) == 0
  STDOUT.flush
ensure
  STDOUT.reopen(saved)
  saved.close
end
raise "Date component oracle mismatch" unless File.binread(File.join(output, "indus.stdout")) == File.binread(File.join(accepted, "cruby.stdout"))
raise "core changed during execution" unless snapshot.call == before
File.write(File.join(output, "runtime.json"), JSON.pretty_generate({role: "DATE_INSTALL_IN_CALLER_REGISTRY_ORIGINAL_REQUIRE_CRUBY_MATCH", through_original_order: 183, initializer_sha256: component.fetch(:initializer_sha256), feature_may_be_marked_loaded: true, native_Date_callbacks_invoked: 0}))
