# Single source of truth for pinned Ruby 4.0.9 etc 1.4.6 C source and mkconstants.rb.
require "digest"

module EtcSourceExtract
  ETC_VERSION = "1.4.6".freeze
  SOURCE_SHA = "132268884a119f8ef110f7f3f6d61925f99c587518362645ca1739084139c6a8".freeze
  MKCONSTANTS_SHA = "8de228a8d766b69533783500f19e2b8490a7f518ebc10c7e2a3d6ab68ad48745".freeze
  VENDOR_SOURCE = File.expand_path("vendor/etc.c", __dir__).freeze
  VENDOR_MKCONSTANTS = File.expand_path("vendor/mkconstants.rb", __dir__).freeze
  ADMITTED_METHODS = %w[Etc.nprocessors].freeze
  EXPECTED_MACROS = {
    "HAVE_SYSCONF" => true,
    "SC_NPROCESSORS_ONLN" => true,
    "HAVE_SCHED_GETAFFINITY" => false,
    "WIN32" => false,
    "VERSION_1_4_6" => true,
  }.freeze

  def self.verify_vendor_sources
    verify_file(VENDOR_SOURCE, SOURCE_SHA, "vendor/etc.c")
    verify_file(VENDOR_MKCONSTANTS, MKCONSTANTS_SHA, "vendor/mkconstants.rb")
    { source: VENDOR_SOURCE, mkconstants: VENDOR_MKCONSTANTS }.freeze
  end

  def self.extract_nprocessors(path = VENDOR_SOURCE)
    verify_file(path, SOURCE_SHA, "vendor/etc.c")
    text = File.read(path)
    start_marker = "static VALUE\netc_nprocessors(VALUE obj)\n{"
    start_index = text.index(start_marker)
    if start_index.nil?
      raise "etc_nprocessors definition not found in #{path}"
    end

    end_marker = "\n}\n#else\n#define etc_nprocessors rb_f_notimplement"
    end_index = text.index(end_marker, start_index)
    if end_index.nil?
      raise "etc_nprocessors closing boundary not found in #{path}"
    end

    body = text.byteslice(start_index, end_index - start_index + 2)
    if !body.include?("sysconf(_SC_NPROCESSORS_ONLN)") || !body.include?('rb_sys_fail("sysconf(_SC_NPROCESSORS_ONLN)")')
      raise "extracted etc_nprocessors missing expected sysconf/_SC_NPROCESSORS_ONLN call"
    end

    {
      source: body.freeze,
      sha256: Digest::SHA256.hexdigest(body).freeze,
      byte_offset: start_index,
      byte_length: body.bytesize,
    }.freeze
  end

  private
    def self.verify_file(path, expected_sha, label)
      actual = Digest::SHA256.file(path).hexdigest
      if actual != expected_sha
        raise "Etc #{label} SHA256 mismatch: expected #{expected_sha}, got #{actual}"
      end
      path
    end
end
