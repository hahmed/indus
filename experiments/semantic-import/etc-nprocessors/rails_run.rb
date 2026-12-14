# Composed Date + Etc + OpenSSL/Digest/HMAC registry -> original Rails 8.1.4 baseline.
# Installs Date and Etc into the SAME caller registry passed to OpenSSLBootstrap.run.
# No source patching, no public-call interception, no core writes.
require "json"
require "digest"
require "fileutils"
require "rbconfig"
require_relative "../date-init/component"
require_relative "component"

gem "prism", "= 1.8.2"
require "prism"
if Prism::VERSION != "1.8.2"
  raise "wrong compiler Prism: #{Prism::VERSION}"
end
if RUBY_VERSION != "4.0.9"
  raise "reference Ruby mismatch: #{RUBY_VERSION}"
end

core, date_scalar, date_bindings, date_accepted, etc_prepared, output = ARGV.first(6).map { File.expand_path(_1) }
entry = ARGV[6] && File.expand_path(ARGV[6])
if !output || File.exist?(output)
  raise "core/date_scalar/date_bindings/date_accepted/etc_prepared/fresh output required"
end

bootstrap = File.join(core, "experiments/openssl-boundary/bootstrap/run.rb")
snapshot = -> do
  (Dir[File.join(core, "lib/**/*.{rb,s}")] + Dir[File.join(core, "experiments/openssl-boundary/bootstrap/*.{rb,c}")]).sort.to_h do |path|
    [path.delete_prefix("#{core}/"), Digest::SHA256.file(path).hexdigest]
  end
end
before = snapshot.call

require File.join(core, "lib/indus")
FileUtils.mkdir_p(output)
File.write(File.join(output, "consumer-core.json"), JSON.pretty_generate(before))

Gem.use_paths(Gem.dir, [Gem.dir, File.expand_path("~/.gem/ruby/4.0.0")])
gem "openssl", "=4.0.0"
gem "rails", "=8.1.4"
Gem.finish_resolve
unless %w[rails railties activesupport].all? { Gem.loaded_specs.fetch(_1).version.to_s == "8.1.4" }
  raise "wrong Rails 8.1.4 baseline dependency closure"
end
paths = Gem.loaded_specs.values.flat_map(&:full_require_paths).uniq
ENV["INDUS_LOAD_PATH"] = paths.join(File::PATH_SEPARATOR)

ARGV.replace(entry ? ["program", entry] : ["rails"])
registry = nil
date_component = nil
etc_component = nil

begin
  require bootstrap
  unless defined?(OpenSSLBootstrap) && OpenSSLBootstrap.respond_to?(:run)
    raise "owner bootstrap installer seam not present"
  end

  registry = Indus::Native::Registry.new
  date_component = DateInitComponent.install(
    registry,
    scalar: date_scalar,
    bindings: date_bindings,
    accepted: date_accepted,
  )
  etc_component = EtcComponent.install(registry, prepared: etc_prepared)
  ENV["INDUS_LOAD_PATH"] = [date_component.fetch(:vendor_load_path), ENV["INDUS_LOAD_PATH"]].compact.join(File::PATH_SEPARATOR)

  File.write(File.join(output, "program.rb"), entry ? File.read(entry) : "require 'rails'\nputs 'rails loaded'\n")
  result = OpenSSLBootstrap.run(registry: registry, arguments: entry ? ["program", entry] : ["rails"])

  required_features = %w[
    date_core date_core.so etc etc.so openssl.so digest.so
    socket.so indus_core_boundary.so io/nonblock.so io/wait.so
  ]
  features = required_features.to_h { [_1, !registry.find_feature(_1).nil?] }
  raise "lost composed native feature" unless features.values.all?
  raise "lost Etc/HMAC/Digest native ABI" unless registry.fetch(:etc_nprocessors) && registry.fetch(:hmac_component_invoke) && registry.fetch(:digest_update)
  raise "core changed during composition" unless snapshot.call == before
  raise "composed program nonzero" unless result == 0

  File.write(File.join(output, "runtime.json"), JSON.pretty_generate({
    role: entry ? "COMPOSED_REDUCER_COMPLETED" : "ORIGINAL_REQUIRE_RAILS_COMPLETED",
    etc_nprocessors_admitted: true,
    native_Date_computation_admitted: false,
  }))
rescue Exception => error
  stage = if error.is_a?(Indus::RequireError)
    "require_expansion"
  elsif error.backtrace&.any? { |line| line.include?("expand_closed_requires") || line.include?("lib/indus/namespaces.rb") }
    "closed_require_namespace_index"
  elsif error.backtrace&.any? { |line| line.include?("lib/indus/metal.rb") }
    "generated_execution"
  else
    "ir_or_compile"
  end
  File.write(File.join(output, "failure.json"), JSON.pretty_generate({
    role: "ACTUAL_COMPOSED_RUN_FAILURE_NOT_A_PASS",
    stage: stage,
    class: error.class.name,
    message: error.message,
    backtrace: error.backtrace&.first(25),
    core_unchanged: snapshot.call == before,
  }))
  raise
ensure
  if registry && date_component && etc_component
    required_features = %w[
      date_core date_core.so etc etc.so openssl.so digest.so
      socket.so indus_core_boundary.so io/nonblock.so io/wait.so
    ]
    features = required_features.to_h { [_1, !registry.find_feature(_1).nil?] }
    File.write(File.join(output, "registry-composition.json"), JSON.pretty_generate({
      date_initializer_sha256: date_component.fetch(:initializer_sha256),
      etc_library_sha256: etc_component.fetch(:library_sha256),
      etc_adapter_sha256: etc_component.fetch(:adapter_sha256),
      etc_init_inventory: etc_component.fetch(:init_inventory),
      native_features: features,
      native_signatures: %i[etc_nprocessors hmac_component_invoke digest_update].to_h { |k| [k, (registry.fetch(k).name rescue nil)] },
    }))
  end
end
