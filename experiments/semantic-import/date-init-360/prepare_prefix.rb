# C leaf for original source effects 1..15; managed effects stay in normal SSA.
require 'json'
require 'digest'
require 'fileutils'
require 'open3'
require_relative 'execution'
require_relative 'import'
DateInit360Execution.assert_lease
profile_path = File.expand_path(ARGV.fetch(0))
out = File.expand_path(ARGV.fetch(1))
raise 'fresh output required' if File.exist?(out)
records = DateInit360Import.records(profile: profile_path)
rows = records.take(15)
float_rows = records[19,2]
raise 'unexpected scalar prefix' unless rows.first['ir_op'] == ['native_ractor_safe',true] && rows.drop(1).all? { %w[intern_id_slot intern_sym_slot].include?(_1['ir_op'][0]) }
FileUtils.mkdir_p(out)
slots = rows.drop(1)
aliases = slots.each_with_index.map { |r,i| "#define #{r['ir_op'][1]} (active->cache[#{i}])" }.join("\n")
names = slots.map { _1['ir_op'][2].dump }.join(',')
body = rows.map { _1.fetch('source').fetch('statement') }.join("\n")
float_body = float_rows.map { _1.fetch('source').fetch('statement') }.join("\n")
c = <<~C
  /* Restricted scalar-only source-effect API, NOT CRuby VALUE ABI.
     VALUE here can ONLY hold an unboxed immediate VM Symbol ID.
     rb_ext_ractor_safe declares THIS feature context; Ractor application APIs
     are outside this closed single-threaded prefix probe. No managed pointers. */
  #include <stdint.h>
  #include <stdlib.h>
  #include <stdio.h>
  #include <string.h>
  #include <stdbool.h>
  #include <math.h>
  #include <float.h>
  _Static_assert(sizeof(double)==8 && sizeof(uintptr_t)==8, "LP64 binary64 required");
  _Static_assert(FLT_RADIX==2 && DBL_MANT_DIG==53 && DBL_MAX_EXP==1024, "IEEE754 binary64 required");
  typedef uintptr_t ID;
  typedef uintptr_t VALUE;
  typedef struct { uintptr_t map[14], cache[14], present, safe, count, done, status, floats_done; double positive, negative; } Prefix;
  static Prefix *active;
  static uintptr_t opens, closes;
  static const char *names[14] = {#{names}};
  static void rb_ext_ractor_safe(int value) { active->safe = !!value; active->count++; }
  #define RB_EXT_RACTOR_SAFE(value) rb_ext_ractor_safe(value)
  static ID rb_intern_const(const char *name) {
    active->count++;
    for (uintptr_t i=0;i<14;i++) if (!strcmp(name,names[i])) return active->map[i];
    active->status=3; return 0; /* status checked before any managed effect */
  }
  #define ID2SYM(id) (id)
  #{aliases}
  #define positive_inf (active->positive)
  #define negative_inf (active->negative)
  static void original_scalar_prefix(void) {
  #{body}
  }
  static void original_static_float_suffix(void) {
  #{float_body}
  }
  void *dp_open(void) { Prefix *p=calloc(1,sizeof(Prefix)); if(p) opens++; return p; }
  void dp_close(void *ptr) { if(ptr) { closes++; free(ptr); fprintf(stderr,"date-prefix: opens=%lu closes=%lu\\n",(unsigned long)opens,(unsigned long)closes); } }
  uintptr_t dp_config(void *ptr, uintptr_t index, uintptr_t word) {
    Prefix *p=ptr; if(!p || index>=14 || p->done) return 1;
    p->map[index]=word; p->present|=((uintptr_t)1<<index); return 0;
  }
  uintptr_t dp_execute(void *ptr) {
    Prefix *p=ptr; if(!p || p->present!=16383) return 1;
    if(p->done || active) return 2;
    p->done=1; active=p; original_scalar_prefix(); active=NULL;
    return p->status || p->count!=15 || p->safe!=1;
  }
  uintptr_t dp_verify(void *ptr,uintptr_t index,uintptr_t word) {
    Prefix *p=ptr; if(!p || !p->done || p->status || index>=14) return 1;
    return p->cache[index]!=word;
  }
  uintptr_t dp_floats(void *ptr) {
    Prefix *p=ptr; if(!p || !p->done || p->status || p->floats_done || active) return 1;
    active=p; original_static_float_suffix(); active=NULL;
    p->floats_done=1; p->count+=2;
    return !(isinf(p->positive) && !signbit(p->positive) && isinf(p->negative) && signbit(p->negative));
  }
  uintptr_t dp_float_ready(void *ptr) {
    Prefix *p=ptr;
    return !p || !p->done || !p->floats_done || p->status || p->count!=17 || active ||
      !isinf(p->positive) || signbit(p->positive) || !isinf(p->negative) || !signbit(p->negative);
  }
  uintptr_t dp_float_bits(void *ptr, uintptr_t index) {
    Prefix *p=ptr;
    if(dp_float_ready(ptr) || index>1) { if(p) p->status=4; return 0; }
    uint64_t bits;
    const double *value=index==0 ? &p->positive : &p->negative;
    memcpy(&bits,value,sizeof(bits));
    return (uintptr_t)bits;
  }
  uintptr_t dp_count(void *ptr) { Prefix *p=ptr; return p?p->count:0; }
C
File.write(File.join(out,'prefix.c'),c)
lib = File.join(out,'prefix.dylib')
command = ['clang','-dynamiclib','-O2','-std=c11','-Wall','-Wextra','-Werror',File.join(out,'prefix.c'),'-o',lib]
stdout,stderr,status = Open3.capture3(*command)
File.write(File.join(out,'build.json'),JSON.pretty_generate(command))
File.write(File.join(out,'build.log'),stdout+stderr)
raise 'scalar prefix build failed' unless status.success?
inputs = %w[import.rb prepare_prefix.rb execution.rb source-effects.json vendor/date_core.c].to_h { [_1,Digest::SHA256.file(File.join(__dir__,_1)).hexdigest] }
File.write(File.join(out,'prefix.json'),JSON.pretty_generate({ role: 'original_source_effects_1_to_15_AND_20_21_native_scalar_leaf_NOT_full_Init',
  library_sha256: Digest::SHA256.file(lib).hexdigest, generated_c_sha256: Digest::SHA256.hexdigest(c),
  profile_path: profile_path,profile_sha256: Digest::SHA256.file(profile_path).hexdigest,inputs: inputs,
  symbol_transport: 'unboxed VM Symbol IDs (immediates), never managed addresses',
  feature_declaration: 'feature-context Ractor-safe flag; single-threaded closed probe; no Ractor application API',
  source_operations: rows,static_float_operations: float_rows,
  producer_runtime: {ruby: RUBY_DESCRIPTION,json: JSON::VERSION},
  scalar_float_transport: 'native_static_double_memcpy_uint64_then_SSA_ffrom' }))
puts 'original_scalar_prefix_prepared_NO_managed_VALUE_ABI'
