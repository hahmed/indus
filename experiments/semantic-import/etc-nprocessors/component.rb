# Caller-registry installer for the sealed original Ruby etc 1.4.6 component.
# Verifies all source, mkconstants, profile, generated C, library and adapter SHA256 seals.
require "json"
require "digest"
require_relative "source_extract"

module EtcComponent
  ROLE = "original_etc_1_4_6_full_init_nprocessors_native_component".freeze

  def self.install(registry, prepared:)
    prepared = File.expand_path(prepared)
    manifest = JSON.parse(File.read(File.join(prepared, "manifest.json")))
    verify_manifest(manifest, prepared)

    lib_path = File.join(prepared, "etc_nprocessors.dylib")
    adapter_path = File.join(prepared, "etc.rb")

    library = Indus::Native::Library.new(lib_path)
    {
      etc_nprocessors: ["etc_component_nprocessors", [], :size_t],
      etc_last_failed: ["etc_component_last_failed", [], :int32],
      etc_last_errno: ["etc_component_last_errno", [], :int32],
    }.each do |key, (symbol, arguments, result)|
      registry.bind(key, library: library, symbol: symbol, arguments: arguments, result: result)
    end

    registry.feature("etc.so", path: adapter_path)
    registry.feature_alias("etc", of: "etc.so")

    {
      library_path: lib_path,
      adapter_path: adapter_path,
      library_sha256: manifest.fetch("library_sha256"),
      adapter_sha256: manifest.fetch("adapter_sha256"),
      source_sha256: manifest.fetch("source_sha256"),
      init_inventory: manifest.fetch("init_inventory"),
      role: ROLE,
    }
  end

  private
    def self.verify_manifest(manifest, prepared)
      if manifest.fetch("role") != ROLE
        raise "Etc component role mismatch"
      end
      if manifest.fetch("etc_version") != EtcSourceExtract::ETC_VERSION
        raise "Etc component version mismatch"
      end
      if manifest.fetch("source_sha256") != EtcSourceExtract::SOURCE_SHA
        raise "Etc component source pin mismatch"
      end
      if manifest.fetch("mkconstants_sha256") != EtcSourceExtract::MKCONSTANTS_SHA
        raise "Etc component mkconstants pin mismatch"
      end

      manifest.fetch("inputs").each do |relative, sha|
        actual = Digest::SHA256.file(File.join(__dir__, relative)).hexdigest
        if actual != sha
          raise "Etc producer input changed: #{relative}"
        end
      end

      profile_path = manifest.fetch("profile_path")
      if Digest::SHA256.file(profile_path).hexdigest != manifest.fetch("profile_sha256")
        raise "Etc profile seal mismatch"
      end
      profile = JSON.parse(File.read(profile_path))
      if !profile.fetch("validated_by_preprocessor") ||
          profile.fetch("source_sha256") != EtcSourceExtract::SOURCE_SHA ||
          profile.fetch("mkconstants_sha256") != EtcSourceExtract::MKCONSTANTS_SHA ||
          profile.fetch("macros") != EtcSourceExtract::EXPECTED_MACROS
        raise "Etc profile contract mismatch"
      end

      extracted = EtcSourceExtract.extract_nprocessors
      if manifest.fetch("extracted_function").fetch("sha256") != extracted.fetch(:sha256)
        raise "Etc extracted function seal mismatch"
      end

      {
        "etc_nprocessors.c" => "generated_c_sha256",
        "etc_nprocessors.dylib" => "library_sha256",
        "etc.rb" => "adapter_sha256",
      }.each do |filename, key|
        actual = Digest::SHA256.file(File.join(prepared, filename)).hexdigest
        if actual != manifest.fetch(key)
          raise "Etc sealed artifact mismatch: #{filename}"
        end
      end
    end
end
