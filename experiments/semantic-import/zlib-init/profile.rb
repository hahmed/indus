# Target preprocessing and complete 177-effect Init_zlib extraction for Ruby 4.0.9 zlib 3.2.3.
require "json"
require "digest"
require "fileutils"
require "open3"
require_relative "source_pins"

module ZlibProfile
  ENV_OVERRIDES = %w[CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH SDKROOT].freeze
  DARWIN_EXTCONF_DEFS = %w[
    -DHAVE_ZLIB_H
    -DHAVE_CRC32_COMBINE
    -DHAVE_ADLER32_COMBINE
    -D_DARWIN_C_SOURCE
    -D_REENTRANT
  ].freeze
  CVAR_OWNERS = {
    "mZlib" => "Zlib",
    "cZError" => "Zlib::Error",
    "cStreamEnd" => "Zlib::StreamEnd",
    "cNeedDict" => "Zlib::NeedDict",
    "cDataError" => "Zlib::DataError",
    "cStreamError" => "Zlib::StreamError",
    "cMemError" => "Zlib::MemError",
    "cBufError" => "Zlib::BufError",
    "cVersionError" => "Zlib::VersionError",
    "cInProgressError" => "Zlib::InProgressError",
    "cZStream" => "Zlib::ZStream",
    "cDeflate" => "Zlib::Deflate",
    "cInflate" => "Zlib::Inflate",
    "cGzipFile" => "Zlib::GzipFile",
    "cGzError" => "Zlib::GzipFile::Error",
    "cNoFooter" => "Zlib::GzipFile::NoFooter",
    "cCRCError" => "Zlib::GzipFile::CRCError",
    "cLengthError" => "Zlib::GzipFile::LengthError",
    "cGzipWriter" => "Zlib::GzipWriter",
    "cGzipReader" => "Zlib::GzipReader",
    "rb_eStandardError" => "StandardError",
    "rb_cObject" => "Object",
    "rb_mEnumerable" => "Enumerable",
  }.freeze

  def self.run(output_dir, ruby_include_root, zlib_include_dir: ZlibSourcePins::DEFAULT_INCLUDE_DIR, provider_lib: ZlibSourcePins::DEFAULT_PROVIDER_LIB)
    out = File.expand_path(output_dir)
    ruby_include_root = File.expand_path(ruby_include_root)
    arch = File.join(ruby_include_root, "arm64-darwin25")

    if !File.file?(File.join(arch, "ruby/config.h"))
      raise "explicit Ruby 4.0.9 arm64-darwin25 target headers required"
    end
    if File.exist?(out)
      raise "fresh output directory required: #{out}"
    end
    if ENV_OVERRIDES.any? { |key| ENV.key?(key) }
      raise "preprocessor environment override unsupported"
    end

    source = ZlibSourcePins.verify_source
    header_path = ZlibSourcePins.verify_header(zlib_include_dir)
    provider = ZlibSourcePins.verify_provider(provider_lib)

    FileUtils.mkdir_p(out)
    probe = File.join(out, "target-probe.c")
    File.write(probe, probe_source(source))

    command = [
      "clang", "-target", "arm64-apple-darwin", "-E",
      *DARWIN_EXTCONF_DEFS,
      "-I#{File.dirname(header_path)}",
      "-I#{arch}", "-I#{ruby_include_root}/ruby/backward", "-I#{ruby_include_root}",
      probe,
    ]
    stdout, stderr, status = Open3.capture3(*command)
    File.write(File.join(out, "command.json"), JSON.pretty_generate(command))
    File.write(File.join(out, "preprocessed.c"), stdout)
    File.write(File.join(out, "stderr"), stderr)
    if !status.success?
      raise "Zlib target preprocessing failed: #{stderr}"
    end

    verify_macros(stdout)
    init_effects = extract_init_effects(stdout)

    ruby_headers = Dir.glob(File.join(ruby_include_root, "**/*.h")).sort.to_h do |path|
      [path.delete_prefix("#{ruby_include_root}/"), Digest::SHA256.file(path).hexdigest]
    end
    profile = {
      target: "arm64-darwin-lp64-ruby4.0-zlib3.2.3-libz1.3.1",
      validated_by_preprocessor: true,
      gem_version: ZlibSourcePins::GEM_VERSION,
      zlib_version: ZlibSourcePins::ZLIB_VERSION,
      macros: ZlibSourcePins::EXPECTED_MACROS,
      source_sha256: ZlibSourcePins::SOURCE_SHA,
      header_path: header_path,
      header_sha256: ZlibSourcePins::HEADER_SHA,
      provider: provider,
      ruby_header_root: ruby_include_root,
      ruby_headers: ruby_headers,
      preprocessed_sha256: Digest::SHA256.hexdigest(stdout),
      compiler: Open3.capture3("clang", "--version").first,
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
        #ifdef HAVE_ZLIB_H
        ZLIB_PROFILE_HAVE_ZLIB_H_TRUE
        #else
        ZLIB_PROFILE_HAVE_ZLIB_H_FALSE
        #endif
        #if GZIP_SUPPORT
        ZLIB_PROFILE_GZIP_SUPPORT_TRUE
        #else
        ZLIB_PROFILE_GZIP_SUPPORT_FALSE
        #endif
        #ifdef HAVE_CRC32_COMBINE
        ZLIB_PROFILE_HAVE_CRC32_COMBINE_TRUE
        #else
        ZLIB_PROFILE_HAVE_CRC32_COMBINE_FALSE
        #endif
        #ifdef HAVE_ADLER32_COMBINE
        ZLIB_PROFILE_HAVE_ADLER32_COMBINE_TRUE
        #else
        ZLIB_PROFILE_HAVE_ADLER32_COMBINE_FALSE
        #endif
        const char *zlib_profile_lib_version = ZLIB_VERSION;
        const char *zlib_profile_gem_version = RUBY_ZLIB_VERSION;
      C
    end

    def self.verify_macros(preprocessed)
      ZlibSourcePins::EXPECTED_MACROS.each do |key, expected|
        if key == "ZLIB_VERSION_1_3_1"
          if !preprocessed.include?('zlib_profile_lib_version = "1.3.1";')
            raise "actual ZLIB_VERSION mismatch; expected 1.3.1 (SDK 1.2.12 fallback forbidden)"
          end
        elsif key == "GEM_VERSION_3_2_3"
          if !preprocessed.include?('zlib_profile_gem_version = "3.2.3";')
            raise "actual RUBY_ZLIB_VERSION mismatch; expected 3.2.3"
          end
        else
          want = expected ? "ZLIB_PROFILE_#{key}_TRUE" : "ZLIB_PROFILE_#{key}_FALSE"
          forbid = expected ? "ZLIB_PROFILE_#{key}_FALSE" : "ZLIB_PROFILE_#{key}_TRUE"
          if !preprocessed.include?(want) || preprocessed.include?(forbid)
            raise "actual macro profile mismatch for #{key}"
          end
        end
      end
    end

    def self.extract_init_effects(preprocessed)
      match = preprocessed.match(/^Init_zlib\(void\)\s*\{(.*?)\n\}/m)
      if match.nil?
        raise "preprocessed Init_zlib(void) body not found"
      end

      raw_lines = match[1].lines
      current_line = 0
      buffer = +""
      stmt_start_line = 0
      statements = []

      raw_lines.each do |line|
        if (m = line.match(/^#\s+(\d+)\s+"([^"]+)"/))
          current_line = Integer(m[1], 10)
          next
        end
        stripped = line.strip
        if stripped.empty?
          current_line += 1
          next
        end
        stmt_start_line = current_line if buffer.empty?
        buffer << " " << stripped
        if buffer.end_with?(";")
          statements << [stmt_start_line, buffer.strip]
          buffer = +""
        end
        current_line += 1
      end
      if !buffer.empty?
        raise "unterminated statement in Init_zlib: #{buffer}"
      end

      effects = {
        "ractor_safe" => [],
        "module" => nil,
        "interns" => [],
        "classes" => [],
        "scalar_constants" => [],
        "module_functions" => [],
        "singleton_methods" => [],
        "instance_methods" => [],
        "alloc_funcs" => [],
        "undef_alloc_funcs" => [],
        "includes" => [],
      }

      order = 0
      statements.each do |src_line, stmt|
        next if stmt.start_with?("VALUE ")
        order += 1

        if (m = stmt.match(/\Arb_ext_ractor_safe\((\d+)\);\z/))
          effects["ractor_safe"] << { "order" => order, "line" => src_line, "value" => m[1] == "1" }
        elsif (m = stmt.match(/\AmZlib = rb_define_module\("([A-Za-z0-9_]+)"\);\z/))
          effects["module"] = { "order" => order, "line" => src_line, "name" => m[1] }
        elsif (m = stmt.match(/\A([a-zA-Z0-9_]+)\s*=\s*rb_intern\("([^"]+)"\);\z/))
          effects["interns"] << { "order" => order, "line" => src_line, "var" => m[1], "name" => m[2] }
        elsif (m = stmt.match(/\A([a-zA-Z0-9_]+)\s*=\s*rb_define_class_under\(([a-zA-Z0-9_]+),\s*"([A-Za-z0-9_]+)",\s*([a-zA-Z0-9_]+)\);\z/))
          parent = CVAR_OWNERS.fetch(m[2])
          superclass = CVAR_OWNERS.fetch(m[4])
          effects["classes"] << {
            "order" => order, "line" => src_line, "var" => m[1],
            "parent" => parent, "name" => m[3], "full_name" => "#{parent}::#{m[3]}",
            "superclass" => superclass,
          }
        elsif (m = stmt.match(/\Arb_define_const\(([a-zA-Z0-9_]+),\s*"([A-Z0-9_]+)",\s*(.+)\);\z/))
          owner = CVAR_OWNERS.fetch(m[1])
          value_kind, value = parse_const_value(m[3])
          effects["scalar_constants"] << {
            "order" => order, "line" => src_line, "owner" => owner,
            "name" => m[2], "kind" => value_kind, "value" => value,
          }
        elsif (m = stmt.match(/rb_define_module_function_.*\(\(([a-zA-Z0-9_]+)\),\s*\("([^"]+)"\),\s*\(([a-zA-Z0-9_]+)\),\s*\((-?\d+)\)\);\z/))
          effects["module_functions"] << {
            "order" => order, "line" => src_line, "owner" => CVAR_OWNERS.fetch(m[1]),
            "name" => m[2], "c_function" => m[3], "arity" => Integer(m[4], 10),
            "visibility" => "module_function", "admitted" => false,
          }
        elsif (m = stmt.match(/rb_define_singleton_method_.*\(\(([a-zA-Z0-9_]+)\),\s*\("([^"]+)"\),\s*\(([a-zA-Z0-9_]+)\),\s*\((-?\d+)\)\);\z/))
          effects["singleton_methods"] << {
            "order" => order, "line" => src_line, "owner" => CVAR_OWNERS.fetch(m[1]),
            "name" => m[2], "c_function" => m[3], "arity" => Integer(m[4], 10),
            "visibility" => "public_singleton", "admitted" => false,
          }
        elsif (m = stmt.match(/rb_define_method_.*\(\(([a-zA-Z0-9_]+)\),\s*\("([^"]+)"\),\s*\(([a-zA-Z0-9_]+)\),\s*\((-?\d+)\)\);\z/))
          mname = m[2]
          vis = %w[initialize initialize_copy].include?(mname) ? "private" : "public"
          effects["instance_methods"] << {
            "order" => order, "line" => src_line, "owner" => CVAR_OWNERS.fetch(m[1]),
            "name" => mname, "c_function" => m[3], "arity" => Integer(m[4], 10),
            "visibility" => vis, "admitted" => false,
          }
        elsif (m = stmt.match(/\Arb_define_attr\(([a-zA-Z0-9_]+),\s*"([^"]+)",\s*(\d+),\s*(\d+)\);\z/))
          owner = CVAR_OWNERS.fetch(m[1])
          if m[3] == "1"
            effects["instance_methods"] << {
              "order" => order, "line" => src_line, "owner" => owner,
              "name" => m[2], "c_function" => "rb_define_attr_reader", "arity" => 0,
              "visibility" => "public", "admitted" => false,
            }
          end
          if m[4] == "1"
            effects["instance_methods"] << {
              "order" => order, "line" => src_line, "owner" => owner,
              "name" => "#{m[2]}=", "c_function" => "rb_define_attr_writer", "arity" => 1,
              "visibility" => "public", "admitted" => false,
            }
          end
        elsif (m = stmt.match(/\Arb_define_alloc_func\(([a-zA-Z0-9_]+),\s*([a-zA-Z0-9_]+)\);\z/))
          effects["alloc_funcs"] << {
            "order" => order, "line" => src_line, "owner" => CVAR_OWNERS.fetch(m[1]),
            "c_function" => m[2], "admitted" => false,
          }
        elsif (m = stmt.match(/\Arb_undef_alloc_func\(([a-zA-Z0-9_]+)\);\z/))
          effects["undef_alloc_funcs"] << {
            "order" => order, "line" => src_line, "owner" => CVAR_OWNERS.fetch(m[1]),
          }
        elsif (m = stmt.match(/\Arb_include_module\(([a-zA-Z0-9_]+),\s*([a-zA-Z0-9_]+)\);\z/))
          effects["includes"] << {
            "order" => order, "line" => src_line, "owner" => CVAR_OWNERS.fetch(m[1]),
            "module" => CVAR_OWNERS.fetch(m[2]),
          }
        else
          raise "unrecognized Init_zlib statement at line #{src_line}: #{stmt}"
        end
      end

      direct_zlib_classes = effects["classes"].count { |c| c["parent"] == "Zlib" }
      gzipfile_classes = effects["classes"].count { |c| c["parent"] == "Zlib::GzipFile" }
      effects["ledger"] = {
        "total_active_calls" => order,
        "scalar_constants" => effects["scalar_constants"].size,
        "direct_zlib_classes" => direct_zlib_classes,
        "zlib_constants_total" => effects["scalar_constants"].size + direct_zlib_classes,
        "gzipfile_classes" => gzipfile_classes,
        "total_classes" => effects["classes"].size,
        "total_constants_all_namespaces" => effects["scalar_constants"].size + effects["classes"].size,
        "module_functions" => effects["module_functions"].size,
        "singleton_methods" => effects["singleton_methods"].size,
        "instance_methods" => effects["instance_methods"].size,
        "alloc_funcs" => effects["alloc_funcs"].size,
        "undef_alloc_funcs" => effects["undef_alloc_funcs"].size,
        "includes" => effects["includes"].size,
        "interns" => effects["interns"].size,
        "ractor_safe" => effects["ractor_safe"].size,
      }

      if order != 177 || effects["scalar_constants"].size != 38 || effects["classes"].size != 19 ||
          effects["module_functions"].size != 6 || effects["singleton_methods"].size != 10 ||
          effects["instance_methods"].size != 83 || effects["alloc_funcs"].size != 4 ||
          effects["undef_alloc_funcs"].size != 2 || effects["includes"].size != 1
        raise "unexpected Init_zlib ledger: #{effects['ledger'].inspect}"
      end

      effects
    end

    def self.parse_const_value(expr)
      if (m = expr.match(/\("([^"]+)"\)\)\z/))
        ["string", m[1]]
      elsif (m = expr.match(/RB_INT2FIX\(\(?(-?\d+|0x[0-9a-fA-F]+)\)?\)/))
        ["integer", Integer(m[1])]
      else
        raise "unsupported Zlib constant expression: #{expr}"
      end
    end
end

if $PROGRAM_NAME == __FILE__
  ZlibProfile.run(ARGV.fetch(0), ARGV.fetch(1))
  puts "zlib_3_2_3_full_177_effect_profile_verified"
end
