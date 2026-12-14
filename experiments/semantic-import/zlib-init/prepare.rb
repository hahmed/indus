# Emits the complete source-derived Zlib 3.2.3 Init_zlib adapter and sealed manifest.
# Preparation stays strictly outside application compilation and execution.
require "json"
require "digest"
require "fileutils"
require_relative "source_pins"

module ZlibPrepare
  ROLE = "original_zlib_3_2_3_full_177_effect_init_admission_no_native_bodies".freeze
  PRODUCER_FILES = %w[
    source_pins.rb
    profile.rb
    prepare.rb
    component.rb
    vendor/zlib.c
  ].freeze
  STREAM_CLASSES = %w[
    Zlib::ZStream
    Zlib::Deflate
    Zlib::Inflate
    Zlib::GzipFile
    Zlib::GzipWriter
    Zlib::GzipReader
  ].freeze

  def self.run(profile_path, output_dir)
    profile_path = File.expand_path(profile_path)
    out = File.expand_path(output_dir)
    if File.exist?(out)
      raise "fresh output directory required: #{out}"
    end

    profile = JSON.parse(File.read(profile_path))
    verify_profile(profile)
    provider = ZlibSourcePins.verify_provider(profile.fetch("provider").fetch("path"))
    init_effects = profile.fetch("init_effects")

    FileUtils.mkdir_p(out)
    adapter = build_adapter_source(init_effects)
    adapter_path = File.join(out, "zlib.rb")
    File.write(adapter_path, adapter)

    inputs = PRODUCER_FILES.to_h do |relative|
      [relative, Digest::SHA256.file(File.join(__dir__, relative)).hexdigest]
    end
    unadmitted_methods =
      init_effects.fetch("module_functions").map { |m| "#{m.fetch('owner')}.#{m.fetch('name')}" } +
      init_effects.fetch("singleton_methods").map { |m| "#{m.fetch('owner')}.#{m.fetch('name')}" } +
      init_effects.fetch("instance_methods").map { |m| "#{m.fetch('owner')}##{m.fetch('name')}" }

    manifest = {
      role: ROLE,
      gem_version: ZlibSourcePins::GEM_VERSION,
      zlib_version: ZlibSourcePins::ZLIB_VERSION,
      source_sha256: ZlibSourcePins::SOURCE_SHA,
      header_path: profile.fetch("header_path"),
      header_sha256: ZlibSourcePins::HEADER_SHA,
      provider: provider,
      profile_path: profile_path,
      profile_sha256: Digest::SHA256.file(profile_path).hexdigest,
      ledger: init_effects.fetch("ledger"),
      init_inventory: {
        admitted_native_bodies: [],
        unadmitted_native_bodies_count: unadmitted_methods.size,
        imported_opaque_classes: STREAM_CLASSES,
        enumerable_to_a_refusal_guard: ["Zlib::GzipReader#to_a (native_origin refuses instance_methods reflection)"],
        rescuable_error_classes: init_effects.fetch("classes").reject { |c| STREAM_CLASSES.include?(c.fetch("full_name")) }.map { |c| c.fetch("full_name") },
      },
      adapter_sha256: Digest::SHA256.hexdigest(adapter),
      inputs: inputs,
      producer_runtime: {
        ruby: RUBY_DESCRIPTION,
        json: JSON::VERSION,
      },
    }
    manifest_path = File.join(out, "manifest.json")
    File.write(manifest_path, JSON.pretty_generate(manifest))
    manifest_path
  end

  private
    def self.verify_profile(profile)
      if !profile.fetch("validated_by_preprocessor")
        raise "Zlib profile was not validated by preprocessor"
      end
      if profile.fetch("source_sha256") != ZlibSourcePins::SOURCE_SHA
        raise "Zlib profile source SHA256 mismatch"
      end
      if profile.fetch("header_sha256") != ZlibSourcePins::HEADER_SHA
        raise "Zlib profile header SHA256 mismatch"
      end
      if profile.fetch("gem_version") != ZlibSourcePins::GEM_VERSION ||
          profile.fetch("zlib_version") != ZlibSourcePins::ZLIB_VERSION
        raise "Zlib profile version mismatch"
      end
      if profile.fetch("macros") != ZlibSourcePins::EXPECTED_MACROS
        raise "Zlib profile macro set mismatch"
      end
    end

    def self.params_for_arity(arity)
      case arity
      when 0 then ""
      when 1 then "(a)"
      when 2 then "(a, b)"
      when 3 then "(a, b, c)"
      when -1 then "(*args)"
      else raise "unsupported Init_zlib arity: #{arity}"
      end
    end

    def self.build_adapter_source(init_effects)
      lines = []
      lines << "# Generated from target-preprocessed Ruby 4.0.9 zlib 3.2.3 Init_zlib (libz 1.3.1)."
      lines << "# All 177 Init_zlib declarations are emitted; all native bodies and stream allocations refuse."
      lines << "module Zlib"

      init_effects.fetch("scalar_constants").each do |const|
        val = const.fetch("kind") == "string" ? const.fetch("value").dump : const.fetch("value").to_s
        lines << "  #{const.fetch('name')} = #{val}"
      end

      init_effects.fetch("module_functions").each do |method|
        name = method.fetch("name")
        params = params_for_arity(method.fetch("arity"))
        lines << "  def #{name}#{params}"
        lines << "    __native_unavailable(#{"Zlib.#{name}".dump})"
        lines << "  end"
        lines << "  module_function :#{name}"
      end

      init_effects.fetch("singleton_methods").select { |m| m.fetch("owner") == "Zlib" }.each do |method|
        name = method.fetch("name")
        params = params_for_arity(method.fetch("arity"))
        lines << "  def self.#{name}#{params}"
        lines << "    __native_unavailable(#{"Zlib.#{name}".dump})"
        lines << "  end"
      end

      singletons_by_owner = init_effects.fetch("singleton_methods").group_by { |m| m.fetch("owner") }
      instances_by_owner = init_effects.fetch("instance_methods").group_by { |m| m.fetch("owner") }
      includes_by_owner = init_effects.fetch("includes").group_by { |i| i.fetch("owner") }

      direct_classes = init_effects.fetch("classes").select { |c| c.fetch("parent") == "Zlib" }
      nested_gzip_classes = init_effects.fetch("classes").select { |c| c.fetch("parent") == "Zlib::GzipFile" }

      direct_classes.each do |klass|
        emit_class(lines, klass, "  ", singletons_by_owner, instances_by_owner, includes_by_owner, nested_gzip_classes)
      end

      lines << "end"
      lines.join("\n") + "\n"
    end

    def self.emit_class(lines, klass, indent, singletons_by_owner, instances_by_owner, includes_by_owner, nested_gzip_classes)
      full = klass.fetch("full_name")
      sup = klass.fetch("superclass")
      sup_expr = sup == "Object" ? "" : " < #{sup}"
      lines << "#{indent}class #{klass.fetch('name')}#{sup_expr}"

      (includes_by_owner[full] || []).each do |inc|
        lines << "#{indent}  include #{inc.fetch('module')}"
        if inc.fetch("module") == "Enumerable" && STREAM_CLASSES.include?(full)
          lines << "#{indent}  def to_a"
          lines << "#{indent}    __native_unavailable(#{"#{full}#to_a".dump})"
          lines << "#{indent}  end"
        end
      end

      if STREAM_CLASSES.include?(full)
        has_init = (instances_by_owner[full] || []).any? { |m| m.fetch("name") == "initialize" }
        if !has_init
          lines << "#{indent}  def initialize(*args)"
          lines << "#{indent}    __native_unavailable(#{"#{full}.new".dump})"
          lines << "#{indent}  end"
        end
      end

      (singletons_by_owner[full] || []).each do |method|
        name = method.fetch("name")
        params = params_for_arity(method.fetch("arity"))
        lines << "#{indent}  def self.#{name}#{params}"
        lines << "#{indent}    __native_unavailable(#{"#{full}.#{name}".dump})"
        lines << "#{indent}  end"
      end

      (instances_by_owner[full] || []).each do |method|
        name = method.fetch("name")
        params = params_for_arity(method.fetch("arity"))
        label = name == "initialize" ? "#{full}.new" : "#{full}##{name}"
        lines << "#{indent}  def #{name}#{params}"
        lines << "#{indent}    __native_unavailable(#{label.dump})"
        lines << "#{indent}  end"
        if method.fetch("visibility") == "private" && name != "initialize"
          lines << "#{indent}  private :#{name}"
        end
      end

      if full == "Zlib::GzipFile"
        nested_gzip_classes.each do |nested|
          emit_class(lines, nested, "#{indent}  ", singletons_by_owner, instances_by_owner, includes_by_owner, [])
        end
      end

      lines << "#{indent}end"
    end
end

if $PROGRAM_NAME == __FILE__
  ZlibPrepare.run(ARGV.fetch(0), ARGV.fetch(1))
  puts "original_zlib_3_2_3_init_component_prepared"
end
