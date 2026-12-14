# Compiles the verbatim original etc_nprocessors C function from Ruby 4.0.9 etc 1.4.6
# and emits the complete Init_etc adapter derived from the target-preprocessed profile.
# Preparation stays outside application compilation and execution.
require "json"
require "digest"
require "fileutils"
require "open3"
require_relative "source_extract"

module EtcPrepare
  ROLE = "original_etc_1_4_6_full_init_nprocessors_native_component".freeze
  PRODUCER_FILES = %w[
    source_extract.rb
    profile.rb
    prepare.rb
    component.rb
    vendor/etc.c
    vendor/mkconstants.rb
  ].freeze

  def self.run(profile_path, output_dir)
    profile_path = File.expand_path(profile_path)
    out = File.expand_path(output_dir)
    if File.exist?(out)
      raise "fresh output directory required: #{out}"
    end

    profile = JSON.parse(File.read(profile_path))
    verify_profile(profile)
    extracted = EtcSourceExtract.extract_nprocessors
    init_effects = profile.fetch("init_effects")

    FileUtils.mkdir_p(out)
    c_source = build_c_source(extracted.fetch(:source))
    c_path = File.join(out, "etc_nprocessors.c")
    lib_path = File.join(out, "etc_nprocessors.dylib")
    adapter_path = File.join(out, "etc.rb")

    File.write(c_path, c_source)
    command = [
      "clang", "-dynamiclib", "-O2", "-std=c11",
      "-Wall", "-Wextra", "-Werror", "-Wno-unused-parameter",
      "-DHAVE_SYSCONF",
      c_path, "-o", lib_path,
    ]
    stdout, stderr, status = Open3.capture3(*command)
    File.write(File.join(out, "build.json"), JSON.pretty_generate(command))
    File.write(File.join(out, "build.log"), stdout + stderr)
    if !status.success?
      raise "Etc native component build failed: #{stdout}#{stderr}"
    end

    adapter = build_adapter_source(init_effects)
    File.write(adapter_path, adapter)

    inputs = PRODUCER_FILES.to_h do |relative|
      [relative, Digest::SHA256.file(File.join(__dir__, relative)).hexdigest]
    end
    all_methods = init_effects.fetch("module_functions") +
      init_effects.fetch("io_methods") +
      init_effects.fetch("struct_methods")
    admitted = all_methods.select { |m| m.fetch("admitted") }.map { |m| "#{m.fetch('owner')}.#{m.fetch('name')}" }
    unadmitted = all_methods.reject { |m| m.fetch("admitted") }.map do |m|
      sep = m.fetch("kind") == "instance_method" ? "#" : "."
      "#{m.fetch('owner')}#{sep}#{m.fetch('name')}"
    end

    manifest = {
      role: ROLE,
      etc_version: EtcSourceExtract::ETC_VERSION,
      source_sha256: EtcSourceExtract::SOURCE_SHA,
      mkconstants_sha256: EtcSourceExtract::MKCONSTANTS_SHA,
      profile_path: profile_path,
      profile_sha256: Digest::SHA256.file(profile_path).hexdigest,
      extracted_function: {
        name: "etc_nprocessors",
        sha256: extracted.fetch(:sha256),
        byte_offset: extracted.fetch(:byte_offset),
        byte_length: extracted.fetch(:byte_length),
      },
      init_inventory: {
        constants_count: init_effects.fetch("constants").size,
        structs: init_effects.fetch("structs").map { |s| [s.fetch("name"), s.fetch("members")] }.to_h,
        admitted_native_bodies: admitted,
        unadmitted_native_bodies: unadmitted,
        unadmitted_init_effects: init_effects.fetch("structs").flat_map do |s|
          name = "Etc::#{s.fetch('name')}"
          effects = ["#{name} < Struct superclass inheritance"]
          effects << "rb_extend_object(#{name}, Enumerable)" if s.fetch("extends_enumerable")
          effects
        end,
        ractor_safe_transitions: init_effects.fetch("ractor_safe_transitions"),
      },
      generated_c_sha256: Digest::SHA256.hexdigest(c_source),
      library_sha256: Digest::SHA256.file(lib_path).hexdigest,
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
        raise "Etc profile was not validated by preprocessor"
      end
      if profile.fetch("source_sha256") != EtcSourceExtract::SOURCE_SHA
        raise "Etc profile source SHA256 mismatch"
      end
      if profile.fetch("mkconstants_sha256") != EtcSourceExtract::MKCONSTANTS_SHA
        raise "Etc profile mkconstants SHA256 mismatch"
      end
      if profile.fetch("etc_version") != EtcSourceExtract::ETC_VERSION
        raise "Etc profile version mismatch"
      end
      if profile.fetch("macros") != EtcSourceExtract::EXPECTED_MACROS
        raise "Etc profile macro set mismatch"
      end
    end

    def self.build_c_source(verbatim_nprocessors)
      <<~C
        /* Narrow scalar-only C boundary for verbatim Ruby etc 1.4.6 etc_nprocessors.
           No CRuby VALUE ABI, no managed pointers, no heap allocation, no callbacks. */
        #include <errno.h>
        #include <stdint.h>
        #include <unistd.h>

        _Static_assert(sizeof(long) == 8 && sizeof(int64_t) == 8, "LP64 required");

        typedef int64_t VALUE;

        static int32_t etc_last_failed_flag = 0;
        static int32_t etc_last_errno_value = 0;

        static void rb_sys_fail(const char *mesg) {
          (void)mesg;
          etc_last_failed_flag = 1;
          etc_last_errno_value = errno;
        }

        #define LONG2NUM(x) ((VALUE)(x))

        /* Verbatim original etc_nprocessors from Ruby 4.0.9 ext/etc/etc.c (1.4.6). */
        #{verbatim_nprocessors}

        int64_t etc_component_nprocessors(void) {
          etc_last_failed_flag = 0;
          etc_last_errno_value = 0;
          VALUE result = etc_nprocessors(0);
          if (etc_last_failed_flag != 0 || result < 0) {
            return -1;
          }
          return result;
        }

        int32_t etc_component_last_failed(void) {
          return etc_last_failed_flag;
        }

        int32_t etc_component_last_errno(void) {
          return etc_last_errno_value;
        }
      C
    end

    def self.params_for_arity(arity)
      case arity
      when 0 then ""
      when 1 then "(arg)"
      when -1 then "(*args)"
      else raise "unsupported Init_etc arity: #{arity}"
      end
    end

    def self.build_adapter_source(init_effects)
      lines = []
      lines << "# Generated from target-preprocessed Ruby 4.0.9 etc 1.4.6 Init_etc."
      lines << "# All Init_etc declarations are executed; only Etc.nprocessors has an admitted native body."
      lines << "module Etc"
      lines << "  VERSION = #{init_effects.fetch('version').dump}"

      init_effects.fetch("constants").each do |name, value|
        lines << "  #{name} = #{value}"
      end

      init_effects.fetch("module_functions").each do |method|
        name = method.fetch("name")
        params = params_for_arity(method.fetch("arity"))
        if method.fetch("admitted")
          lines << "  def #{name}(*args)"
          lines << "    if !args.empty?"
          lines << '      raise ArgumentError, "wrong number of arguments (given #{args.size}, expected 0)"'
          lines << "    end"
          lines << "    count = __native_call(:etc_nprocessors)"
          lines << "    if __native_call(:etc_last_failed) != 0"
          lines << "      err = __native_call(:etc_last_errno)"
          lines << '      __native_fatal_refusal("Etc.nprocessors: sysconf(_SC_NPROCESSORS_ONLN) failed (errno=#{err}); SystemCallError unsupported")'
          lines << "    end"
          lines << "    count"
          lines << "  end"
        else
          lines << "  def #{name}#{params}"
          lines << "    __native_unavailable(#{"Etc.#{name}".dump})"
          lines << "  end"
        end
        lines << "  module_function :#{name}"
      end

      struct_methods_by_owner = init_effects.fetch("struct_methods").group_by { |m| m.fetch("owner") }
      init_effects.fetch("structs").each do |struct|
        name = struct.fetch("name")
        member_list = struct.fetch("members")
        symbols = member_list.map { |m| ":#{m}" }.join(", ")
        lines << "  class #{name}"
        lines << "    def self.members"
        lines << "      [#{symbols}]"
        lines << "    end"
        lines << "    def initialize(*args)"
        lines << "      __native_unavailable(#{"Etc::#{name}.new".dump})"
        lines << "    end"
        (struct_methods_by_owner["Etc::#{name}"] || []).each do |method|
          mname = method.fetch("name")
          mparams = params_for_arity(method.fetch("arity"))
          lines << "    def self.#{mname}#{mparams}"
          lines << "      __native_unavailable(#{"Etc::#{name}.#{mname}".dump})"
          lines << "    end"
        end
        lines << "  end"
      end

      lines << "end"

      init_effects.fetch("io_methods").each do |method|
        name = method.fetch("name")
        params = params_for_arity(method.fetch("arity"))
        lines << "class IO"
        lines << "  def #{name}#{params}"
        lines << "    __native_unavailable(#{"IO##{name}".dump})"
        lines << "  end"
        lines << "end"
      end

      lines.join("\n") + "\n"
    end
end

if $PROGRAM_NAME == __FILE__
  EtcPrepare.run(ARGV.fetch(0), ARGV.fetch(1))
  puts "original_etc_1_4_6_full_init_nprocessors_component_prepared"
end
