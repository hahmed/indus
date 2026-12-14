# Full unchanged Date TU; source-ordered native registration records, never bodies.
# An unresolved inspection image is NEVER admitted/loaded. Final link is strict.
require "json"
require "digest"
require "fileutils"
require "open3"
require_relative "execution"
require_relative "source_details"
require_relative "method_effects"
DateInit360Execution.assert_lease
profile_path, output = ARGV.first(2).map { File.expand_path(_1) }
raise "profile/fresh output required" unless output && !File.exist?(output)
raise "compiler environment override unsupported" if %w[CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH SDKROOT].any? { ENV.key?(_1) }
profile = DateInit360Import.load_profile(profile_path)
records = DateInit360SourceDetails.records(profile: profile)
rows = records.select { %w[define_alloc_refusal define_method_refusal reopen_core_method_refusal undef_singleton_method].include?(_1.fetch("ir_op").first) }
raise "closed 150 native effects required" unless rows.size == 150
specifications = rows.map do |row|
  op = row.fetch("ir_op")
  kind, owner, name, visibility, arity = case op.first
  when "define_alloc_refusal" then [2, op[1], "", 0, 1]
  when "undef_singleton_method" then [3, "DateTime", op[2], 0, 0]
  when "reopen_core_method_refusal" then [0, op[1], op[2], 0, op[4]]
  else [op[1] == "singleton_method" ? 1 : 0, op[2], op[3], op[1] == "private_method" ? 1 : 0, op[5]]
  end
  effect = DateInit360MethodEffects.for(row)
  visibility = effect.fetch(:visibility) == :private ? 1 : 0 if effect
  owner_id = {"Date" => 1, "DateTime" => 2, "Time" => 3}.fetch(owner)
  function = kind == 3 ? "NULL" : "(Callback)&#{row.fetch('source_function').fetch('name')}"
  {row: row, kind: kind, owner: owner, owner_id: owner_id, name: name, visibility: visibility, arity: arity, callback: function}
end
reference = DateInit360MethodEffects.reference(rows)
FileUtils.mkdir_p(output)
File.write(File.join(output, "cruby-method-effects.json"), JSON.pretty_generate(reference))
%w[date_core.c date_tmx.h].each { FileUtils.cp(File.join(__dir__, "vendor", _1), File.join(output, _1)) }
initializers = specifications.map { "[#{_1[:row].fetch('order')}]={#{_1[:owner_id]},#{_1[:name].dump},#{_1[:callback]},#{_1[:kind]},#{_1[:visibility]},#{_1[:arity]}}" }.join(",\n")
getters = specifications.reject { _1[:kind] == 3 }.map do |spec|
  order = spec[:row].fetch("order")
  "void *dm_callback_#{order}(void *ptr) { Inventory *p=ptr; if(!p || p->status || !p->seen[#{order}]) return NULL; uintptr_t word; memcpy(&word,&p->captured[#{order}].callback,sizeof(word)); return (void*)word; }"
end
switches = rows.map { "case #{_1.fetch('order')}: #{_1.fetch('source').fetch('statement')} break;" }.join("\n")
c = <<~C
  /* Original bodies compiled, NOT admitted/invoked. Class words are ONLY closed
     nonzero VM Symbol identities; no Ruby/VM object layout crosses this seam. */
  #include "date_core.c"
  #include <stdint.h>
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  typedef void (*Callback)(void);
  _Static_assert(sizeof(Callback)==sizeof(uintptr_t) && sizeof(void*)==sizeof(uintptr_t), "LP64 code word required");
  typedef struct { unsigned owner; const char *name; Callback callback; int kind, visibility, arity; } Spec;
  typedef struct { Spec captured[184]; uintptr_t owners[184],seen[184],status,current,calls,singleton_class; } Inventory;
  static const Spec expected[184]={#{initializers}};
  static const uintptr_t order_list[150]={#{rows.map { _1.fetch('order') }.join(',')}};
  static Inventory *active_inventory;
  static uintptr_t opens,closes;
  /* Canonical Time's scalar binding mirror, not a fake Ruby class object. */
  VALUE rb_cTime;
  int dm_protect_unadmitted_imports(void);
  static void record_method(VALUE owner,const char *name,Callback callback,int arity,int kind,int visibility) {
    Inventory *p=active_inventory;
    if(!p) abort();
    uintptr_t order=p->current;
    const Spec *e=&expected[order];
    /* CRuby rb_define_method forces private instance lifecycle methods. */
    if(kind==0 && (!strcmp(name,"initialize") || !strcmp(name,"initialize_copy"))) visibility=1;
    if(p->seen[order] || (uintptr_t)owner!=p->owners[order] || strcmp(name,e->name) || callback!=e->callback || arity!=e->arity || kind!=e->kind || visibility!=e->visibility || (kind==3 && !p->singleton_class)) { p->status=3; return; }
    p->captured[order]=(Spec){e->owner,name,callback,kind,visibility,arity}; p->seen[order]=1; p->calls++;
  }
  static VALUE singleton_owner(VALUE owner) {
    Inventory *p=active_inventory;
    if(!p || expected[p->current].kind!=3 || (uintptr_t)owner!=p->owners[p->current]) { if(p) p->status=4; return 0; }
    p->singleton_class=1; return owner;
  }
  #undef rb_define_method
  #undef rb_define_singleton_method
  #undef rb_define_private_method
  #undef rb_define_alloc_func
  #undef rb_undef_method
  #undef CLASS_OF
  #define rb_define_method(o,n,f,a) record_method(o,n,(Callback)(f),a,0,0)
  #define rb_define_singleton_method(o,n,f,a) record_method(o,n,(Callback)(f),a,1,0)
  #define rb_define_private_method(o,n,f,a) record_method(o,n,(Callback)(f),a,0,1)
  #define rb_define_alloc_func(o,f) record_method(o,"",(Callback)(f),1,2,0)
  #define rb_undef_method(o,n) record_method(o,n,NULL,0,3,0)
  #define CLASS_OF(o) singleton_owner(o)
  static void original_registration(uintptr_t order) {
    switch(order) { #{switches} default: active_inventory->status=5; }
  }
  void *dm_open(void) { if(dm_protect_unadmitted_imports()) return NULL; Inventory *p=calloc(1,sizeof(Inventory)); if(p) opens++; return p; }
  void dm_close(void *ptr) { if(ptr) { free(ptr); closes++; fprintf(stderr,"date-method-inventory: opens=%lu closes=%lu\\n",(unsigned long)opens,(unsigned long)closes); } }
  uintptr_t dm_register(void *ptr,uintptr_t order,uintptr_t owner) {
    Inventory *p=ptr;
    if(!p || p->status || order>=184 || !owner || p->calls>=150 || order_list[p->calls]!=order || active_inventory) return 1;
    const Spec *e=&expected[order];
    p->current=order; p->owners[order]=owner; p->singleton_class=0;
    if(e->owner==1) cDate=(VALUE)owner;
    else if(e->owner==2) cDateTime=(VALUE)owner;
    else if(e->owner==3) rb_cTime=(VALUE)owner;
    else return 1;
    active_inventory=p; original_registration(order); active_inventory=NULL;
    return p->status || !p->seen[order];
  }
  uintptr_t dm_verify(void *ptr,uintptr_t order,uintptr_t owner) {
    Inventory *p=ptr;
    if(!p || p->status || order>=184 || !p->seen[order] || p->owners[order]!=owner) return 1;
    const Spec *e=&expected[order], *r=&p->captured[order];
    return r->owner!=e->owner || strcmp(r->name,e->name) || r->callback!=e->callback || r->kind!=e->kind || r->visibility!=e->visibility || r->arity!=e->arity;
  }
  uintptr_t dm_count(void *ptr) { Inventory *p=ptr; return p ? p->calls : 0; }
  #{getters.join("\n")}
C
File.write(File.join(output, "inventory.c"), c)
exports = %w[dm_open dm_close dm_register dm_verify dm_count] + specifications.reject { _1[:kind] == 3 }.map { "dm_callback_#{_1[:row].fetch('order')}" }
File.write(File.join(output, "exports"), exports.map { "_#{_1}\n" }.join)
root = profile.fetch("header_root")
common = ["clang", "-target", "arm64-apple-darwin", "-dynamiclib", "-O2", "-std=c11", "-include", "stdbool.h",
  "-DHAVE_RB_CATEGORY_WARN", "-DHAVE_TIMEZONE", "-D_XOPEN_SOURCE", "-D_DARWIN_C_SOURCE", "-D_DARWIN_UNLIMITED_SELECT", "-D_REENTRANT",
  "-I#{root}/arm64-darwin25", "-I#{root}/ruby/backward", "-I#{root}", File.join(output, "inventory.c"),
  "-Wl,-dead_strip", "-Wl,-exported_symbols_list,#{File.join(output, 'exports')}"]
# Inspection ONLY. No manifest is issued for this image; NEVER dlopen it.
File.write(File.join(output, "PROBE_ONLY.c"), "int dm_protect_unadmitted_imports(void) { return 0; }\n")
command = common + [File.join(output, "PROBE_ONLY.c"), "-Wl,-undefined,dynamic_lookup", "-o", File.join(output, "UNRESOLVED_DO_NOT_LOAD.dylib")]
File.write(File.join(output, "probe-build.json"), JSON.pretty_generate(command))
stdout, stderr, status = Open3.capture3(*command)
File.write(File.join(output, "probe-build.log"), stdout + stderr)
raise "method inventory inspection compilation failed" unless status.success?
undefined, errors, status = Open3.capture3("nm", "-u", File.join(output, "UNRESOLVED_DO_NOT_LOAD.dylib"))
File.write(File.join(output, "probe-undefined.txt"), undefined + errors)
raise "undefined inspection failed" unless status.success?
imports = JSON.parse(File.read(File.join(__dir__, "method_imports.json")))
actual = undefined.lines.map(&:strip).reject(&:empty?)
closed = imports.values_at("functions", "data", "system").flatten
raise "unknown import REFUSED: #{(actual - closed).join(', ')}" unless (actual - closed).empty?
raise "body import closure changed" unless ((imports.fetch("functions") + imports.fetch("data")) - actual).empty?
# These symbols are NOT implementations/VM values. Callback bodies are refused
# before native entry. Function imports terminate; data imports are unreadable.
assembly = +".section __TEXT,__text,regular,pure_instructions\n.p2align 2\n.globl _dm_forbidden_import\n.private_extern _dm_forbidden_import\n_dm_forbidden_import:\n  mov w0, #86\n  b __Exit\n"
imports.fetch("functions").each do |symbol|
  raise "invalid unadmitted function symbol" unless /\A_[a-zA-Z_]\w*\z/.match?(symbol)
  assembly << ".globl #{symbol}\n.private_extern #{symbol}\n.set #{symbol}, _dm_forbidden_import\n"
end
assembly << ".section __DATA,__dm_unadmitted,regular\n.p2align 14\n.globl _dm_unadmitted_import_page\n.private_extern _dm_unadmitted_import_page\n_dm_unadmitted_import_page:\n"
imports.fetch("data").each do |symbol|
  raise "invalid unadmitted data symbol" unless /\A_[a-zA-Z_]\w*\z/.match?(symbol)
  assembly << ".globl #{symbol}\n.private_extern #{symbol}\n#{symbol}:\n.quad 0\n"
end
raise "too many unavailable data symbols" unless imports.fetch("data").size * 8 < 16384
assembly << ".space #{16384 - imports.fetch('data').size * 8}\n"
File.write(File.join(output, "unadmitted.S"), assembly)
File.write(File.join(output, "unadmitted.c"), <<~C)
  #include <sys/mman.h>
  #include <unistd.h>
  #include <stdint.h>
  extern char dm_unadmitted_import_page[];
  int dm_protect_unadmitted_imports(void) {
    if(getpagesize()!=16384 || (uintptr_t)dm_unadmitted_import_page%16384) return 1;
    return mprotect(dm_unadmitted_import_page,16384,PROT_NONE);
  }
C
command = common + [File.join(output, "unadmitted.c"), File.join(output, "unadmitted.S"), "-Wl,-undefined,error", "-o", File.join(output, "inventory.dylib")]
File.write(File.join(output, "build.json"), JSON.pretty_generate(command))
stdout, stderr, status = Open3.capture3(*command)
File.write(File.join(output, "build.log"), stdout + stderr)
raise "strict final inventory link failed" unless status.success?
undefined, errors, status = Open3.capture3("nm", "-u", File.join(output, "inventory.dylib"))
File.write(File.join(output, "undefined.txt"), undefined + errors)
raise "final symbol audit failed" unless status.success? && (undefined.lines.map(&:strip).reject(&:empty?) - imports.fetch("system")).empty?
linked, errors, status = Open3.capture3("otool", "-L", File.join(output, "inventory.dylib"))
File.write(File.join(output, "linked.txt"), linked + errors)
raise "libruby/foreign dependency refused" unless status.success? && linked.lines.drop(1).all? { _1.include?(File.join(output, "inventory.dylib")) || _1.include?("/usr/lib/libSystem.B.dylib") }
File.write(File.join(output, "methods.json"), JSON.pretty_generate({
  role: "ORIGINAL_NATIVE_REGISTRATIONS_ONLY_ALL_CALLBACK_BODIES_UNADMITTED",
  source_sha256: DateInit360Import::SOURCE_SHA, model_sha256: DateInit360Import::MODEL_SHA,
  profile_path: profile_path, profile_sha256: Digest::SHA256.file(profile_path).hexdigest,
  operations: rows, exports: exports, source_order: rows.map { _1.fetch("order") },
  native_owner_transport: "nonzero distinct immediate VM Symbol IDs, NOT class object addresses",
  callbacks_invoked: 0, cruby_method_effects: reference, unadmitted_function_imports: imports.fetch("functions"),
  unreadable_body_only_data_imports: imports.fetch("data"), data_guard_bytes: 16384,
  inputs: %w[prepare_methods.rb method_imports.json method_effects.rb execution.rb source_details.rb import.rb vendor/date_core.c vendor/date_tmx.h source-effects.json].to_h { [_1, Digest::SHA256.file(File.join(__dir__, _1)).hexdigest] },
  artifacts: %w[cruby-method-effects.json inventory.c inventory.dylib unadmitted.c unadmitted.S exports date_core.c date_tmx.h undefined.txt linked.txt].to_h { [_1, Digest::SHA256.file(File.join(output, _1)).hexdigest] }
}))
puts "original_native_registration_inventory_prepared_NOT_runtime_or_method_body_admission"
