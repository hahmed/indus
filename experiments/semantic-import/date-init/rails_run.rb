# One composed Date + OWNER OpenSSL/Digest/HMAC registry -> original Rails.
# Only the owner's explicit caller-registry/output-dir API is consumed.
# No source patching, public-call interception, preparation, or CORE writes.
require "json"
require "digest"
require "fileutils"
require "rbconfig"
require_relative "execution"
require_relative "component"
DateInitExecution.assert_lease
gem "prism", "= 1.8.2"
require "prism"
raise 'wrong compiler Prism' unless Prism::VERSION == '1.8.2'
core, scalar, bindings, accepted, output = ARGV.first(5).map { File.expand_path(_1) }
entry = ARGV[5] && File.expand_path(ARGV[5])
raise "core/scalar/bindings/accepted/fresh output required" unless output && !File.exist?(output)
raise "reference Ruby mismatch" unless RUBY_VERSION == "4.0.9"
bootstrap = File.join(core, "experiments/openssl-boundary/bootstrap/run.rb")
snapshot = -> {
  (Dir[File.join(core, "lib/**/*.{rb,s}")] + Dir[File.join(core, "experiments/openssl-boundary/bootstrap/*.{rb,c}")]).sort.to_h do |path|
    [path.delete_prefix(core + "/"), Digest::SHA256.file(path).hexdigest]
  end
}
before = snapshot.call
# Load the compiler's own Prism pin BEFORE resolving Rails' dependency closure.
require File.join(core, 'lib/indus')
FileUtils.mkdir_p(output)
File.write(File.join(output, "consumer-core.json"), JSON.pretty_generate(before))
FileUtils.cp(bootstrap, File.join(output, "upstream-bootstrap.rb"))
%w[rails_run.rb component.rb].each { FileUtils.cp(File.join(__dir__, _1), File.join(output, _1)) }
# Explicit readonly prepared inputs. No producer commands or gem mutation here.
prepared_root = File.expand_path("../artifacts", __dir__)
reference = File.join(core, "build/openssl-bootstrap")
ENV["INDUS_OPENSSL_PROFILE"] ||= File.join(reference, "profile.json")
ENV["INDUS_LIBCRYPTO"] ||= File.join(reference, "libopenssl-reference.dylib")
ENV["INDUS_LIBSSL"] ||= ENV.fetch("INDUS_LIBCRYPTO")
ENV["INDUS_DIGEST_ARENA"] ||= File.join(reference, "digest_arena.dylib")
ENV["INDUS_HMAC_COMPONENT"] ||= File.join(prepared_root, "hmac-provider355-sealed-20261210T122321-27913/component/prepared")
# Activate, but do NOT require, one exact dependency closure. This is readonly
# RubyGems resolution, not installation and not a host Ruby application fallback.
Gem.use_paths(Gem.dir, [Gem.dir, File.expand_path('~/.gem/ruby/4.0.0')])
gem 'openssl', '=4.0.0'
gem 'rails', '=8.1.4'
Gem.finish_resolve
raise 'wrong Rails dependency closure' unless %w[rails railties activesupport].all? { Gem.loaded_specs.fetch(_1).version.to_s == '8.1.4' }
paths = Gem.loaded_specs.values.flat_map(&:full_require_paths).uniq
ENV['INDUS_LOAD_PATH'] = paths.join(File::PATH_SEPARATOR)
File.write(File.join(output, 'resolved-gems.json'), JSON.pretty_generate(Gem.loaded_specs.sort.to_h.transform_values { {version: _1.version.to_s, full_gem_path: _1.full_gem_path, require_paths: _1.full_require_paths} }))
ARGV.replace(entry ? ["program", entry] : ["rails"])
begin
  require bootstrap
  raise "owner bootstrap installer seam not present" unless defined?(OpenSSLBootstrap) && OpenSSLBootstrap.respond_to?(:run)
  registry = Indus::Native::Registry.new
  date_component = DateInitComponent.install(registry, scalar: scalar, bindings: bindings, accepted: accepted)
  ENV["INDUS_LOAD_PATH"] = [date_component.fetch(:vendor_load_path), ENV["INDUS_LOAD_PATH"]].compact.join(File::PATH_SEPARATOR)
  File.write(File.join(output, "program.rb"), entry ? File.read(entry) : "require 'rails'\nputs 'rails loaded'\n")
  File.write(File.join(output, "environment.json"), JSON.pretty_generate({ruby: RUBY_DESCRIPTION, json: JSON::VERSION, environment: ENV.to_h.select { |key, _| key.start_with?("INDUS_", "GEM_") }}))
  options = {registry: registry, arguments: entry ? ["program", entry] : ["rails"]}
  options[:output_dir] = File.join(output, "bootstrap") if OpenSSLBootstrap.method(:run).parameters.any? { |_, name| name == :output_dir }
  result = OpenSSLBootstrap.run(**options)
  features = %w[date_core date_core.so openssl.so digest.so socket.so indus_core_boundary.so io/nonblock.so io/wait.so].to_h { [_1, !registry.find_feature(_1).nil?] }
  raise "lost composed native feature" unless features.values.all?
  raise "lost HMAC or Digest native ABI" unless registry.fetch(:hmac_component_invoke) && registry.fetch(:digest_update)
  raise "core changed during composition" unless snapshot.call == before
  raise "composed program nonzero" unless result == 0
  File.write(File.join(output, "runtime.json"), JSON.pretty_generate({role: entry ? "COMPOSED_REDUCER_COMPLETED" : "ORIGINAL_REQUIRE_RAILS_COMPLETED", native_Date_computation_admitted: false}))
rescue Exception => error
  File.write(File.join(output, "failure.json"), JSON.pretty_generate({
    role: "ACTUAL_COMPOSED_RUN_FAILURE_NOT_A_PASS", class: error.class.name, message: error.message,
    backtrace: error.backtrace, core_unchanged: snapshot.call == before
  }))
  raise
ensure
  if registry && date_component
    features = %w[date_core date_core.so openssl.so digest.so socket.so indus_core_boundary.so io/nonblock.so io/wait.so].to_h { [_1, !registry.find_feature(_1).nil?] }
    File.write(File.join(output, 'registry-composition.json'), JSON.pretty_generate({
      date_initializer_sha256: date_component.fetch(:initializer_sha256),
      original_date_wrapper_sha256: date_component.fetch(:wrapper_sha256), native_features: features,
      native_signatures: %i[hmac_component_invoke digest_update].to_h { |key| [key, (registry.fetch(key).name rescue nil)] },
      role: 'SAME_CALLER_REGISTRY_SOURCE_SCHEMA_NOT_VM_EXECUTION_PROOF'
    }))
  end
end
