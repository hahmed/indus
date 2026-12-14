# Version-exact Date translation-unit profile producer (3.5.1 baseline OR 3.6.0 Fizzy target).
# Preprocesses the exact target's unchanged date_core.c; never reuses another version's profile.
require "json"
require "digest"
require "fileutils"
require "open3"
require_relative "../date-init/execution"
require_relative "targets"

DateInitExecution.assert_lease
raise "compiler environment override unsupported" if %w[CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH SDKROOT].any? { ENV.key?(_1) }

version, out, header_root = ARGV.first(3)
raise "usage: profile.rb <3.5.1|3.6.0> <fresh-output-dir> <ruby-header-root>" unless version && out && header_root
out = File.expand_path(out)
header_root = File.realpath(header_root)
raise "fresh output required" if File.exist?(out)

target = DateRuntimeTargets.resolve(version)
FileUtils.mkdir_p(out)
FileUtils.cp(target.fetch(:date_core_path), File.join(out, "date_core.c"))
FileUtils.cp(target.fetch(:date_tmx_path), File.join(out, "date_tmx.h"))

preprocessed = File.join(out, "date_core.i")
cmd = [
  "clang", "-target", "arm64-apple-darwin", "-E", "-std=c11", "-include", "stdbool.h",
  "-DHAVE_RB_CATEGORY_WARN", "-DHAVE_TIMEZONE", "-D_XOPEN_SOURCE", "-D_DARWIN_C_SOURCE",
  "-D_DARWIN_UNLIMITED_SELECT", "-D_REENTRANT",
  "-I#{header_root}/arm64-darwin25", "-I#{header_root}/ruby/backward", "-I#{header_root}",
  File.join(out, "date_core.c"), "-o", preprocessed,
]
stdout, stderr, status = Open3.capture3(*cmd)
File.write(File.join(out, "preprocess.log"), stdout + stderr)
raise "Date #{version} preprocessing failed:\n#{stdout}#{stderr}" unless status.success?

profile = {
  role: "VERSION_EXACT_DATE_TU_PREPROCESSED_PROFILE_NOT_EXECUTION",
  target_version: version,
  target_label: target.fetch(:label),
  source_sha256: target.fetch(:date_core_sha256),
  header_sha256: target.fetch(:date_tmx_sha256),
  header_root: header_root,
  preprocessed_path: preprocessed,
  preprocessed_sha256: Digest::SHA256.file(preprocessed).hexdigest,
  inputs: {
    "profile.rb" => Digest::SHA256.file(__FILE__).hexdigest,
    "targets.rb" => Digest::SHA256.file(File.join(__dir__, "targets.rb")).hexdigest,
  },
}
File.write(File.join(out, "profile.json"), JSON.pretty_generate(profile))
puts "date_runtime_profile_verified version=#{version} label=#{target.fetch(:label)}"
