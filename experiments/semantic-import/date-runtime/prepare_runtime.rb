# Sealed original-source pure-C Date calendar runtime leaf.
# Compiles unchanged date_core.c (3.5.1 baseline OR 3.6.0 Fizzy target) with
# strict version-exact profile binding, strict linking, and zero unadmitted CRuby imports.
# Executes original pure-C calendar helpers, NOT original Ruby-facing C method bodies.
require "json"
require "digest"
require "fileutils"
require "open3"
require_relative "../date-init/execution"
require_relative "targets"

DateInitExecution.assert_lease
raise "compiler environment override unsupported" if %w[CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH SDKROOT].any? { ENV.key?(_1) }

version, profile_path, output = ARGV.first(3)
raise "usage: prepare_runtime.rb <3.5.1|3.6.0> <profile.json> <fresh-output-dir>" unless version && profile_path && output
profile_path = File.expand_path(profile_path)
output = File.expand_path(output)
raise "fresh output required" if File.exist?(output)

target = DateRuntimeTargets.resolve(version)
profile = JSON.parse(File.read(profile_path))

unless profile.fetch("role") == "VERSION_EXACT_DATE_TU_PREPROCESSED_PROFILE_NOT_EXECUTION"
  raise "Date runtime requires version-exact Date profile"
end
unless profile.fetch("target_version") == version
  raise "Date profile version mismatch: expected #{version}, got #{profile['target_version'].inspect}"
end
unless profile.fetch("source_sha256") == target.fetch(:date_core_sha256)
  raise "Date profile source_sha256 mismatch for #{version}"
end
unless profile.fetch("header_sha256") == target.fetch(:date_tmx_sha256)
  raise "Date profile header_sha256 mismatch for #{version}"
end
unless Digest::SHA256.file(profile.fetch("preprocessed_path")).hexdigest == profile.fetch("preprocessed_sha256")
  raise "Date profile preprocessed output changed"
end
profile.fetch("inputs").each do |path, sha|
  unless Digest::SHA256.file(File.join(__dir__, path)).hexdigest == sha
    raise "Date profile producer changed: #{path}"
  end
end

ALLOWED_SYSTEM_IMPORTS = %w[
  __Exit
  ___stack_chk_fail
  ___stack_chk_guard
  ___stderrp
  _abort
  _fprintf
  _getpagesize
  _mprotect
  dyld_stub_binder
].freeze

FileUtils.mkdir_p(output)
FileUtils.cp(target.fetch(:date_core_path), File.join(output, "date_core.c"))
FileUtils.cp(target.fetch(:date_tmx_path), File.join(output, "date_tmx.h"))

runtime_c = <<~'C'
  /* Original unchanged date_core.c TU compiled for pure-C calendar helpers only.
     No Ruby VALUE objects cross this boundary; no C heap allocation per Date. */
  #include "date_core.c"
  #include <limits.h>
  #include <stdint.h>
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>

  _Static_assert(sizeof(double) == 8 && sizeof(uint64_t) == 8, "LP64 binary64 required");
  _Static_assert(sizeof(int) == 4 && sizeof(unsigned) == 4, "32-bit int required");

  enum {
    DR_OK = 0,
    DR_ERR_INVALID_DATE = 1,
    DR_ERR_OUT_OF_DOMAIN = 2,
    DR_ERR_INVALID_START = 3,
    DR_ERR_UNSUPPORTED = 4,
  };

  int dr_protect_unadmitted_imports(void);
  static uintptr_t dr_opens, dr_closes;
  static int dr_guard_state;

  void *dr_open(void) {
    if (dr_protect_unadmitted_imports()) return NULL;
    positive_inf = HUGE_VAL;
    negative_inf = -HUGE_VAL;
    dr_opens++;
    return &dr_guard_state;
  }

  void dr_close(void *ptr) {
    if (ptr == &dr_guard_state) {
      dr_closes++;
      fprintf(stderr, "date-runtime: opens=%lu closes=%lu\n",
              (unsigned long)dr_opens, (unsigned long)dr_closes);
    }
  }

  static uint64_t dr_pack_double(double v) {
    uint64_t bits = 0;
    memcpy(&bits, &v, sizeof(bits));
    return bits;
  }

  static double dr_unpack_double(uint64_t bits) {
    double v = 0.0;
    memcpy(&v, &bits, sizeof(v));
    return v;
  }

  static uint64_t dr_pack_w0(unsigned flags, int jd) {
    return ((uint64_t)(uint32_t)flags) | (((uint64_t)(uint32_t)jd) << 32);
  }

  static uint64_t dr_pack_w1(int year, unsigned pc) {
    return ((uint64_t)(uint32_t)year) | (((uint64_t)(uint32_t)pc) << 32);
  }

  static void dr_unpack_simple(uint64_t w0, uint64_t w1, uint64_t w2, union DateData *out) {
    memset(out, 0, sizeof(*out));
    out->s.flags = (unsigned)(uint32_t)(w0 & 0xffffffffu) & ~COMPLEX_DAT;
    out->s.jd = (int)(uint32_t)(w0 >> 32);
    out->s.nth = INT2FIX(0);
    out->s.sg = (date_sg_t)dr_unpack_double(w2);
    out->s.year = (int)(uint32_t)(w1 & 0xffffffffu);
    out->s.pc = (unsigned)(uint32_t)(w1 >> 32);
  }

  static int dr_decode_sg(int32_t sg_mode, int64_t sg_int, double *out_sg) {
    if (sg_mode == 0) {
      *out_sg = (double)sg_int;
    } else if (sg_mode == 1) {
      *out_sg = positive_inf;
    } else if (sg_mode == 2) {
      *out_sg = negative_inf;
    } else {
      return DR_ERR_UNSUPPORTED;
    }
    if (!c_valid_start_p(*out_sg)) return DR_ERR_INVALID_START;
    return DR_OK;
  }

  static int dr_compute_civil(int64_t year, int64_t month, int64_t day,
                              int32_t sg_mode, int64_t sg_int,
                              uint64_t *out_w0, uint64_t *out_w1, uint64_t *out_w2) {
    double sg = 0.0;
    int sg_status = dr_decode_sg(sg_mode, sg_int, &sg);
    if (sg_status != DR_OK) return sg_status;
    if (month < INT_MIN || month > INT_MAX || day < INT_MIN || day > INT_MAX)
      return DR_ERR_OUT_OF_DOMAIN;
    /* Bounded scalar domain: nth == 0 for both Julian and Gregorian periods. */
    if (year < -4712 || year > 579675) return DR_ERR_OUT_OF_DOMAIN;

    double style = guess_style(INT2FIX((long)year), sg);
    int rm = 0, rd = 0, rjd = 0, ns = 0;
    unsigned flags = 0;
    if (style < 0) {
      if (!c_valid_gregorian_p((int)year, (int)month, (int)day, &rm, &rd))
        return DR_ERR_INVALID_DATE;
      rjd = 0;
      flags = HAVE_CIVIL;
    } else if (style > 0) {
      if (!c_valid_julian_p((int)year, (int)month, (int)day, &rm, &rd))
        return DR_ERR_INVALID_DATE;
      c_civil_to_jd((int)year, rm, rd, style, &rjd, &ns);
      if (rjd < 0 || rjd >= CM_PERIOD) return DR_ERR_OUT_OF_DOMAIN;
      flags = HAVE_JD | HAVE_CIVIL;
    } else {
      if (!c_valid_civil_p((int)year, (int)month, (int)day, sg, &rm, &rd, &rjd, &ns))
        return DR_ERR_INVALID_DATE;
      if (rjd < 0 || rjd >= CM_PERIOD) return DR_ERR_OUT_OF_DOMAIN;
      flags = HAVE_JD | HAVE_CIVIL;
    }

    *out_w0 = dr_pack_w0(flags, rjd);
    *out_w1 = dr_pack_w1((int)year, PACK2(rm, rd));
    *out_w2 = dr_pack_double((double)(date_sg_t)sg);
    return DR_OK;
  }

  uint64_t dr_alloc_w0(void) { return dr_pack_w0(HAVE_JD, 0); }
  uint64_t dr_alloc_w2(void) { return dr_pack_double((double)(date_sg_t)DEFAULT_SG); }

  int32_t dr_civil_status(int64_t year, int64_t month, int64_t day, int32_t sg_mode, int64_t sg_int) {
    uint64_t w0 = 0, w1 = 0, w2 = 0;
    return (int32_t)dr_compute_civil(year, month, day, sg_mode, sg_int, &w0, &w1, &w2);
  }

  uint64_t dr_civil_w0(int64_t year, int64_t month, int64_t day, int32_t sg_mode, int64_t sg_int) {
    uint64_t w0 = 0, w1 = 0, w2 = 0;
    if (dr_compute_civil(year, month, day, sg_mode, sg_int, &w0, &w1, &w2) != DR_OK) abort();
    return w0;
  }

  uint64_t dr_civil_w1(int64_t year, int64_t month, int64_t day, int32_t sg_mode, int64_t sg_int) {
    uint64_t w0 = 0, w1 = 0, w2 = 0;
    if (dr_compute_civil(year, month, day, sg_mode, sg_int, &w0, &w1, &w2) != DR_OK) abort();
    return w1;
  }

  uint64_t dr_civil_w2(int64_t year, int64_t month, int64_t day, int32_t sg_mode, int64_t sg_int) {
    uint64_t w0 = 0, w1 = 0, w2 = 0;
    if (dr_compute_civil(year, month, day, sg_mode, sg_int, &w0, &w1, &w2) != DR_OK) abort();
    return w2;
  }

  int64_t dr_year(uint64_t w0, uint64_t w1, uint64_t w2) {
    union DateData d;
    dr_unpack_simple(w0, w1, w2, &d);
    return (int64_t)m_year(&d);
  }

  int64_t dr_mon(uint64_t w0, uint64_t w1, uint64_t w2) {
    union DateData d;
    dr_unpack_simple(w0, w1, w2, &d);
    return (int64_t)m_mon(&d);
  }

  int64_t dr_mday(uint64_t w0, uint64_t w1, uint64_t w2) {
    union DateData d;
    dr_unpack_simple(w0, w1, w2, &d);
    return (int64_t)m_mday(&d);
  }
C

File.write(File.join(output, "runtime.c"), runtime_c)
exports = %w[dr_open dr_close dr_alloc_w0 dr_alloc_w2 dr_civil_status dr_civil_w0 dr_civil_w1 dr_civil_w2 dr_year dr_mon dr_mday]
File.write(File.join(output, "exports"), exports.map { "_#{_1}\n" }.join)

root = profile.fetch("header_root")
common = [
  "clang", "-target", "arm64-apple-darwin", "-dynamiclib", "-O2", "-std=c11", "-include", "stdbool.h",
  "-DHAVE_RB_CATEGORY_WARN", "-DHAVE_TIMEZONE", "-D_XOPEN_SOURCE", "-D_DARWIN_C_SOURCE",
  "-D_DARWIN_UNLIMITED_SELECT", "-D_REENTRANT",
  "-I#{root}/arm64-darwin25", "-I#{root}/ruby/backward", "-I#{root}",
  File.join(output, "runtime.c"),
  "-Wl,-dead_strip", "-Wl,-exported_symbols_list,#{File.join(output, 'exports')}",
]

# Guard page for unadmitted data symbols; dead-stripped leaf must import ONLY libSystem.
File.write(File.join(output, "unadmitted.S"), <<~ASM)
  .section __DATA,__dr_unadmitted,regular
  .p2align 14
  .globl _dr_unadmitted_import_page
  .private_extern _dr_unadmitted_import_page
  _dr_unadmitted_import_page:
  .space 16384
ASM

File.write(File.join(output, "unadmitted.c"), <<~C)
  #include <sys/mman.h>
  #include <unistd.h>
  #include <stdint.h>
  extern char dr_unadmitted_import_page[];
  int dr_protect_unadmitted_imports(void) {
    if (getpagesize() != 16384 || (uintptr_t)dr_unadmitted_import_page % 16384) return 1;
    return mprotect(dr_unadmitted_import_page, 16384, PROT_NONE);
  }
C

final_cmd = common + [File.join(output, "unadmitted.c"), File.join(output, "unadmitted.S"), "-Wl,-undefined,error", "-o", File.join(output, "runtime.dylib")]
stdout, stderr, status = Open3.capture3(*final_cmd)
File.write(File.join(output, "build.log"), stdout + stderr)
raise "strict Date runtime link failed:\n#{stdout}#{stderr}" unless status.success?

undefined, errors, status = Open3.capture3("nm", "-u", File.join(output, "runtime.dylib"))
File.write(File.join(output, "undefined.txt"), undefined + errors)
actual = undefined.lines.map(&:strip).reject(&:empty?)
unknown = actual - ALLOWED_SYSTEM_IMPORTS
raise "unadmitted Date runtime import REFUSED: #{unknown.join(', ')}" unless status.success? && unknown.empty?

linked, errors, status = Open3.capture3("otool", "-L", File.join(output, "runtime.dylib"))
File.write(File.join(output, "linked.txt"), linked + errors)
unless status.success? && linked.lines.drop(1).all? { _1.include?(File.join(output, "runtime.dylib")) || _1.include?("/usr/lib/libSystem.B.dylib") }
  raise "libruby/foreign dependency refused"
end

manifest = {
  role: "ORIGINAL_PURE_C_DATE_CALENDAR_COMPUTATION_WITH_INLINE_SCALAR_PAYLOAD_NOT_ORIGINAL_RUBY_C_METHOD_BODIES",
  target_version: version,
  target_label: target.fetch(:label),
  source_sha256: target.fetch(:date_core_sha256),
  header_sha256: target.fetch(:date_tmx_sha256),
  profile_path: profile_path,
  profile_sha256: Digest::SHA256.file(profile_path).hexdigest,
  exports: exports,
  system_imports: actual,
  unadmitted_function_imports: [],
  unadmitted_data_imports: [],
  data_guard_bytes: 16384,
  ownership: "inline_scalar_native_words_zero_c_heap_allocation",
  inputs: {
    "prepare_runtime.rb" => Digest::SHA256.file(__FILE__).hexdigest,
    "targets.rb" => Digest::SHA256.file(File.join(__dir__, "targets.rb")).hexdigest,
  },
  artifacts: %w[runtime.c runtime.dylib unadmitted.c unadmitted.S exports date_core.c date_tmx.h undefined.txt linked.txt].to_h do |name|
    [name, Digest::SHA256.file(File.join(output, name)).hexdigest]
  end,
}
File.write(File.join(output, "runtime.json"), JSON.pretty_generate(manifest))
puts "date_runtime_prepared version=#{version} label=#{target.fetch(:label)} system_imports=#{actual.size} unadmitted=0"
