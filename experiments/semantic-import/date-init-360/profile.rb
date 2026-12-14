# Actual preprocessing of the full original translation unit, NO native build.
require 'json'
require 'digest'
require 'fileutils'
require 'open3'
require_relative 'execution'
DateInit360Execution.assert_lease
out = File.expand_path(ARGV.fetch(0))
include_root = File.expand_path(ARGV.fetch(1)) # explicit Ruby 4.0.9 include/ruby-4.0.0
arch = File.join(include_root,'arm64-darwin25')
raise 'explicit target headers required' unless File.file?(File.join(arch,'ruby/config.h'))
raise 'fresh output required' if File.exist?(out)
FileUtils.mkdir_p(out)
source = File.join(__dir__,'vendor/date_core.c')
raise 'Date source pin' unless Digest::SHA256.file(source).hexdigest == 'f96d2c694804a9a36e91f34ff0d747b36ddff9a3e20f6e286ffb17030efe2d31'
raise 'preprocessor environment override unsupported' if %w[CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH SDKROOT].any? { ENV.key?(_1) }
probe = File.join(out,'target-probe.c')
File.write(probe, <<~C)
  #include #{source.dump}
  #ifdef NDEBUG
  DATE_PROFILE_NDEBUG_TRUE
  #else
  DATE_PROFILE_NDEBUG_FALSE
  #endif
  #ifdef HAVE_RB_EXT_RACTOR_SAFE
  DATE_PROFILE_RACTOR_TRUE
  #else
  DATE_PROFILE_RACTOR_FALSE
  #endif
  #if (LONG_MAX / DAY_IN_SECONDS) > SECOND_IN_NANOSECONDS
  DATE_PROFILE_LONG_BRANCH_TRUE
  #else
  DATE_PROFILE_LONG_BRANCH_FALSE
  #endif
  #ifdef HAVE_LONG_LONG
  DATE_PROFILE_LONGLONG_TRUE
  #else
  DATE_PROFILE_LONGLONG_FALSE
  #endif
C
# Installed date 3.6.0 build flags, with explicit target/header locations.
command = ['clang','-target','arm64-apple-darwin','-E','-include','stdbool.h',
  '-DHAVE_RB_CATEGORY_WARN','-DHAVE_TIMEZONE','-D_XOPEN_SOURCE','-D_DARWIN_C_SOURCE',
  '-D_DARWIN_UNLIMITED_SELECT','-D_REENTRANT',"-I#{arch}","-I#{include_root}/ruby/backward","-I#{include_root}",probe]
stdout,stderr,status = Open3.capture3(*command)
File.write(File.join(out,'command.json'),JSON.pretty_generate(command))
File.write(File.join(out,'preprocessed.c'),stdout)
File.write(File.join(out,'stderr'),stderr)
raise 'Date target preprocessing failed' unless status.success?
%w[NDEBUG RACTOR LONG_BRANCH LONGLONG].each do |key|
  raise "actual macro profile mismatch #{key}" unless stdout.include?("DATE_PROFILE_#{key}_TRUE") && !stdout.include?("DATE_PROFILE_#{key}_FALSE")
end
raise 'Rational macro expansion mismatch' unless stdout.match?(/half_days_in_day\s*=\s*rb_rational_new\s*\(/)
headers = Dir.glob(File.join(include_root,'**/*.h')).sort.to_h { [_1.delete_prefix(include_root+'/'),Digest::SHA256.file(_1).hexdigest] }
profile = { target: 'arm64-darwin-lp64-ruby4.0-release',validated_by_preprocessor: true,
  macros: { NDEBUG: true,HAVE_RB_EXT_RACTOR_SAFE: true,LONG_MAX_DIV_DAY_GT_NS: true,HAVE_LONG_LONG: true },
  source_sha256: Digest::SHA256.file(source).hexdigest,
  ndebug_origin: 'date_core.c explicitly undefines then defines NDEBUG before assert.h',
  rational_macro_callee: 'rb_rational_new', header_root: include_root,headers: headers,
  preprocessed_sha256: Digest::SHA256.hexdigest(stdout),compiler: Open3.capture3('clang','--version')[0] }
File.write(File.join(out,'profile.json'),JSON.pretty_generate(profile))
puts 'actual_full_translation_unit_profile_verified_NOT_execution'
