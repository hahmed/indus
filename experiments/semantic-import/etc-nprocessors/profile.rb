# Target preprocessing and full Init_etc effect extraction from original Ruby 4.0.9 etc 1.4.6.
require "json"
require "digest"
require "fileutils"
require "open3"
require "rbconfig"
require_relative "source_extract"

module EtcProfile
  ENV_OVERRIDES = %w[CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH SDKROOT].freeze
  DARWIN_EXTCONF_DEFS = %w[
    -DHAVE_SYSCONF
    -DHAVE_UNISTD_H
    -DHAVE_CONFSTR
    -DHAVE_FPATHCONF
    -DHAVE_GETLOGIN
    -DHAVE_GETPWENT
    -DHAVE_GETGRENT
    -DHAVE_UNAME
    -DHAVE_SYS_UTSNAME_H
    -DHAVE_STRUCT_PASSWD_PW_PASSWD
    -DHAVE_STRUCT_PASSWD_PW_GECOS
    -DHAVE_STRUCT_PASSWD_PW_CHANGE
    -DHAVE_STRUCT_PASSWD_PW_CLASS
    -DHAVE_STRUCT_PASSWD_PW_EXPIRE
    -DHAVE_STRUCT_GROUP_GR_PASSWD
    -D_DARWIN_C_SOURCE
    -D_REENTRANT
  ].freeze

  def self.run(output_dir, include_root)
    out = File.expand_path(output_dir)
    include_root = File.expand_path(include_root)
    arch = File.join(include_root, "arm64-darwin25")

    if !File.file?(File.join(arch, "ruby/config.h"))
      raise "explicit Ruby 4.0.9 arm64-darwin25 target headers required"
    end
    if File.exist?(out)
      raise "fresh output directory required: #{out}"
    end
    if ENV_OVERRIDES.any? { |key| ENV.key?(key) }
      raise "preprocessor environment override unsupported"
    end

    vendor = EtcSourceExtract.verify_vendor_sources
    FileUtils.mkdir_p(out)

    constdefs_path = File.join(out, "constdefs.h")
    gen_out, gen_err, gen_status = Open3.capture3(RbConfig.ruby, vendor.fetch(:mkconstants), "-o", constdefs_path)
    if !gen_status.success?
      raise "mkconstants.rb failed: #{gen_out}#{gen_err}"
    end

    probe = File.join(out, "target-probe.c")
    File.write(probe, probe_source(vendor.fetch(:source)))

    command = [
      "clang", "-target", "arm64-apple-darwin", "-E",
      *DARWIN_EXTCONF_DEFS,
      "-I#{out}", "-I#{arch}", "-I#{include_root}/ruby/backward", "-I#{include_root}",
      probe,
    ]
    stdout, stderr, status = Open3.capture3(*command)
    File.write(File.join(out, "command.json"), JSON.pretty_generate(command))
    File.write(File.join(out, "preprocessed.c"), stdout)
    File.write(File.join(out, "stderr"), stderr)
    if !status.success?
      raise "Etc target preprocessing failed: #{stderr}"
    end

    verify_macros(stdout)
    verify_nprocessors_expansion(stdout)
    constants = extract_constants(stdout)
    init_effects = extract_init_effects(stdout, constants)

    headers = Dir.glob(File.join(include_root, "**/*.h")).sort.to_h do |path|
      [path.delete_prefix("#{include_root}/"), Digest::SHA256.file(path).hexdigest]
    end
    compiler_version = Open3.capture3("clang", "--version").first
    profile = {
      target: "arm64-darwin-lp64-ruby4.0-etc1.4.6",
      validated_by_preprocessor: true,
      etc_version: EtcSourceExtract::ETC_VERSION,
      macros: EtcSourceExtract::EXPECTED_MACROS,
      source_sha256: EtcSourceExtract::SOURCE_SHA,
      mkconstants_sha256: EtcSourceExtract::MKCONSTANTS_SHA,
      constdefs_sha256: Digest::SHA256.file(constdefs_path).hexdigest,
      header_root: include_root,
      headers: headers,
      preprocessed_sha256: Digest::SHA256.hexdigest(stdout),
      compiler: compiler_version,
      init_effects: init_effects,
    }
    profile_path = File.join(out, "profile.json")
    File.write(profile_path, JSON.pretty_generate(profile))
    profile_path
  end

  private
    def self.probe_source(source)
      <<~C
        #include #{source.dump}
        #ifdef HAVE_SYSCONF
        ETC_PROFILE_HAVE_SYSCONF_TRUE
        #else
        ETC_PROFILE_HAVE_SYSCONF_FALSE
        #endif
        #ifdef _SC_NPROCESSORS_ONLN
        ETC_PROFILE_SC_NPROCESSORS_ONLN_TRUE
        #else
        ETC_PROFILE_SC_NPROCESSORS_ONLN_FALSE
        #endif
        #if defined(HAVE_SCHED_GETAFFINITY) && defined(CPU_ALLOC)
        ETC_PROFILE_HAVE_SCHED_GETAFFINITY_TRUE
        #else
        ETC_PROFILE_HAVE_SCHED_GETAFFINITY_FALSE
        #endif
        #ifdef _WIN32
        ETC_PROFILE_WIN32_TRUE
        #else
        ETC_PROFILE_WIN32_FALSE
        #endif
        const char *etc_profile_version_probe = RUBY_ETC_VERSION;
      C
    end

    def self.verify_macros(preprocessed)
      EtcSourceExtract::EXPECTED_MACROS.each do |key, expected|
        if key == "VERSION_1_4_6"
          if !preprocessed.include?('etc_profile_version_probe = "1.4.6";')
            raise "actual RUBY_ETC_VERSION mismatch; expected 1.4.6"
          end
        else
          want = expected ? "ETC_PROFILE_#{key}_TRUE" : "ETC_PROFILE_#{key}_FALSE"
          forbid = expected ? "ETC_PROFILE_#{key}_FALSE" : "ETC_PROFILE_#{key}_TRUE"
          if !preprocessed.include?(want) || preprocessed.include?(forbid)
            raise "actual macro profile mismatch for #{key}"
          end
        end
      end
    end

    def self.verify_nprocessors_expansion(preprocessed)
      match = preprocessed.match(/etc_nprocessors\(VALUE obj\)\s*\{(.*?)\n\}/m)
      if match.nil?
        raise "preprocessed etc_nprocessors body not found"
      end
      body = match[1]
      if !body.include?("sysconf(") || !body.include?('rb_sys_fail("sysconf(_SC_NPROCESSORS_ONLN)")')
        raise "preprocessed etc_nprocessors did not expand to sysconf(_SC_NPROCESSORS_ONLN)"
      end
    end

    def self.extract_constants(preprocessed)
      match = preprocessed.match(/init_constants\(VALUE mod\)\s*\{(.*?)\n\}/m)
      if match.nil?
        raise "preprocessed init_constants body not found"
      end
      constants = {}
      match[1].scan(/rb_define_const\(mod,\s*"([A-Z0-9_]+)",\s*\(\([^<]+<\s*\((-?\d+|0x[0-9a-fA-F]+)\)/) do |name, raw|
        constants[name] = Integer(raw)
      end
      if constants.empty?
        raise "no target constants extracted from preprocessed init_constants"
      end
      total_calls = match[1].scan(/rb_define_const\(mod,/).size
      if constants.size != total_calls
        raise "parsed #{constants.size} constants but init_constants has #{total_calls} rb_define_const calls"
      end
      constants
    end

    def self.extract_init_effects(preprocessed, constants)
      match = preprocessed.match(/Init_etc\(void\)\s*\{(.*?)\n\}/m)
      if match.nil?
        raise "preprocessed Init_etc body not found"
      end
      body = match[1].lines.reject { |line| line.start_with?("#") }.join

      if !body.include?('mEtc = rb_define_module("Etc");')
        raise "Init_etc missing rb_define_module(\"Etc\")"
      end
      if !body.include?('rb_define_const(mEtc, "VERSION"') || !body.include?('"1.4.6"')
        raise "Init_etc missing Etc::VERSION = \"1.4.6\""
      end

      module_functions = []
      io_methods = []
      struct_methods = []

      body.scan(/\(\(mEtc\),\s*\("([a-z_]+)"\),\s*\(([a-z_]+)\),\s*\((-?\d+)\)\);/) do |name, fn, arity|
        module_functions << {
          "owner" => "Etc",
          "kind" => "module_function",
          "name" => name,
          "c_function" => fn,
          "arity" => Integer(arity, 10),
          "admitted" => EtcSourceExtract::ADMITTED_METHODS.include?("Etc.#{name}"),
        }
      end

      body.scan(/\(\(rb_cIO\),\s*\("([a-z_]+)"\),\s*\(([a-z_]+)\),\s*\((-?\d+)\)\);/) do |name, fn, arity|
        io_methods << {
          "owner" => "IO",
          "kind" => "instance_method",
          "name" => name,
          "c_function" => fn,
          "arity" => Integer(arity, 10),
          "admitted" => false,
        }
      end

      structs = []
      body.scan(/s(Passwd|Group)\s*=\s*rb_struct_define_under\(mEtc,\s*"(Passwd|Group)",(.*?)\(\(void\*\)0\)\);/m) do |var, name, raw_members|
        members = raw_members.scan(/"([a-z_]+)"/).flatten
        extended = body.include?("rb_extend_object(s#{var}, rb_mEnumerable);")
        structs << {
          "owner" => "Etc",
          "name" => name,
          "members" => members,
          "extends_enumerable" => extended,
        }
      end

      body.scan(/\(\(s(Passwd|Group)\),\s*\("([a-z_]+)"\),\s*\(([a-z_]+)\),\s*\((-?\d+)\)\);/) do |var, name, fn, arity|
        struct_methods << {
          "owner" => "Etc::#{var}",
          "kind" => "singleton_method",
          "name" => name,
          "c_function" => fn,
          "arity" => Integer(arity, 10),
          "admitted" => false,
        }
      end

      ractor_calls = body.scan(/rb_ext_ractor_safe\((\d+)\);/).flatten.map { |v| v == "1" }

      if module_functions.size != 19 || io_methods.size != 1 || structs.size != 2 || struct_methods.size != 2
        raise "unexpected Init_etc effect counts: mf=#{module_functions.size} io=#{io_methods.size} structs=#{structs.size} sm=#{struct_methods.size}"
      end

      {
        "module" => "Etc",
        "version" => EtcSourceExtract::ETC_VERSION,
        "ractor_safe_transitions" => ractor_calls,
        "constants" => constants,
        "module_functions" => module_functions,
        "io_methods" => io_methods,
        "structs" => structs,
        "struct_methods" => struct_methods,
      }
    end
end

if $PROGRAM_NAME == __FILE__
  EtcProfile.run(ARGV.fetch(0), ARGV.fetch(1))
  puts "etc_1_4_6_full_init_profile_verified"
end
