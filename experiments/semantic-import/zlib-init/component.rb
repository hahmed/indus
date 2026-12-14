# Caller-registry installer for the sealed original Ruby 4.0.9 zlib 3.2.3 Init_zlib component.
# Verifies source, zlib.h 1.3.1 header, libz 1.3.1 provider, profile, producer and adapter seals.
require "json"
require "digest"
require_relative "source_pins"

module ZlibInitComponent
  ROLE = "original_zlib_3_2_3_full_177_effect_init_admission_no_native_bodies".freeze

  STREAM_CLASSES = %i[
    Zlib::ZStream
    Zlib::Deflate
    Zlib::Inflate
    Zlib::GzipFile
    Zlib::GzipWriter
    Zlib::GzipReader
  ].freeze

  def self.install(registry, prepared:)
    prepared = File.expand_path(prepared)
    manifest = JSON.parse(File.read(File.join(prepared, "manifest.json")))
    verify_manifest(manifest, prepared)

    STREAM_CLASSES.each { |klass| registry.imported_class(klass) }
    adapter_path = File.join(prepared, "zlib.rb")
    registry.feature("zlib.so", path: adapter_path)
    registry.feature_alias("zlib", of: "zlib.so")

    {
      adapter_path: adapter_path,
      adapter_sha256: manifest.fetch("adapter_sha256"),
      source_sha256: manifest.fetch("source_sha256"),
      header_sha256: manifest.fetch("header_sha256"),
      provider: manifest.fetch("provider"),
      ledger: manifest.fetch("ledger"),
      role: ROLE,
    }
  end

  private
    def self.verify_manifest(manifest, prepared)
      if manifest.fetch("role") != ROLE
        raise "Zlib component role mismatch"
      end
      if manifest.fetch("gem_version") != ZlibSourcePins::GEM_VERSION ||
          manifest.fetch("zlib_version") != ZlibSourcePins::ZLIB_VERSION
        raise "Zlib component version mismatch"
      end
      if manifest.fetch("source_sha256") != ZlibSourcePins::SOURCE_SHA
        raise "Zlib component source pin mismatch"
      end
      if manifest.fetch("header_sha256") != ZlibSourcePins::HEADER_SHA
        raise "Zlib component header pin mismatch"
      end

      ZlibSourcePins.verify_header(File.dirname(manifest.fetch("header_path")))
      provider = ZlibSourcePins.verify_provider(manifest.fetch("provider").fetch("path"))
      if provider[:sha256] != manifest.fetch("provider").fetch("sha256") ||
          provider[:zlib_version] != manifest.fetch("provider").fetch("zlib_version") ||
          provider[:compile_flags] != manifest.fetch("provider").fetch("compile_flags")
        raise "Zlib component provider seal mismatch"
      end

      manifest.fetch("inputs").each do |relative, sha|
        actual = Digest::SHA256.file(File.join(__dir__, relative)).hexdigest
        if actual != sha
          raise "Zlib producer input changed: #{relative}"
        end
      end

      profile_path = manifest.fetch("profile_path")
      if Digest::SHA256.file(profile_path).hexdigest != manifest.fetch("profile_sha256")
        raise "Zlib profile seal mismatch"
      end
      profile = JSON.parse(File.read(profile_path))
      if !profile.fetch("validated_by_preprocessor") ||
          profile.fetch("source_sha256") != ZlibSourcePins::SOURCE_SHA ||
          profile.fetch("header_sha256") != ZlibSourcePins::HEADER_SHA ||
          profile.fetch("macros") != ZlibSourcePins::EXPECTED_MACROS
        raise "Zlib profile contract mismatch"
      end

      adapter_actual = Digest::SHA256.file(File.join(prepared, "zlib.rb")).hexdigest
      if adapter_actual != manifest.fetch("adapter_sha256")
        raise "Zlib sealed adapter mismatch"
      end
    end
end
