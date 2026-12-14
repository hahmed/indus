/* RESTRICTED native-component compatibility header. NOT Ruby's VALUE ABI.
 * Only C-owned metadata + synchronous readonly views; no managed objects/GC. */
#ifndef HMAC_COMPONENT_OSSL_H
#define HMAC_COMPONENT_OSSL_H
#include <stdint.h>
#include <stddef.h>
#include <stdarg.h>
#include <assert.h>
#include <limits.h>
#include <openssl/evp.h>
#include <openssl/err.h>
#include <openssl/asn1.h>
#include <openssl/objects.h>
#define OSSL_USE_PROVIDER 1
#define HAVE_ERR_GET_ERROR_ALL 1
#define PRIsVALUE "V"
#define RUBY_TYPED_FREE_IMMEDIATELY 1
#define RUBY_TYPED_WB_PROTECTED 2
typedef uintptr_t VALUE;
typedef uintptr_t ID;
typedef struct rb_data_type_struct {
    const char *wrap_struct_name;
    struct { void (*dmark)(void *); void (*dfree)(void *); size_t (*dsize)(const void *); void (*dcompact)(void *); } function;
    const struct rb_data_type_struct *parent;
    void *data;
    uintptr_t flags;
} rb_data_type_t;
#define Qnil ((VALUE)0)
#define Qtrue ((VALUE)2)
#define Qfalse ((VALUE)4)
#define NIL_P(v) ((v) == Qnil)
extern VALUE mOSSL, eOSSLError, rb_cObject, rb_eRuntimeError, dOSSL;
VALUE rb_define_class_under(VALUE,const char *,VALUE);
void rb_define_alloc_func(VALUE,VALUE (*)(VALUE));
void hc_define_method(VALUE,const char *,void (*)(void),int);
#define rb_define_method(c,n,f,a) hc_define_method(c,n,(void (*)(void))(f),a)
void rb_define_alias(VALUE,const char *,const char *);
ID rb_intern_const(const char *);
VALUE hc_wrap(VALUE,const rb_data_type_t *,void *);
void *hc_data_get(VALUE,const rb_data_type_t *);
void **hc_data_slot(VALUE);
#define TypedData_Wrap_Struct(c,t,p) hc_wrap(c,t,p)
#define TypedData_Get_Struct(v,T,t,out) ((out) = (T *)hc_data_get(v,t))
#define RTYPEDDATA_DATA(v) (*hc_data_slot(v))
VALUE hc_string_value(VALUE *);
char *hc_string_ptr(VALUE);
long hc_string_len(VALUE);
int hc_string_lenint(VALUE);
const char *hc_string_cstr(VALUE *);
#define StringValue(v) hc_string_value(&(v))
#define StringValueCStr(v) hc_string_cstr(&(v))
#define RSTRING_PTR(v) hc_string_ptr(v)
#define RSTRING_LEN(v) hc_string_len(v)
#define RSTRING_LENINT(v) hc_string_lenint(v)
VALUE rb_str_new(const char *,long);
void rb_str_set_len(VALUE,long);
VALUE rb_str_cat_cstr(VALUE,const char *);
VALUE rb_str_catf(VALUE,const char *,...);
VALUE rb_vsprintf(const char *,va_list);
VALUE rb_sprintf(const char *,...);
VALUE rb_ary_new(void);
VALUE rb_ary_push(VALUE,VALUE);
VALUE rb_exc_new_str(VALUE,VALUE);
_Noreturn void rb_exc_raise(VALUE);
VALUE rb_ivar_set(VALUE,ID,VALUE);
void rb_check_frozen(VALUE);
int rb_obj_is_kind_of(VALUE,VALUE);
_Noreturn void rb_warn(const char *,...);
const EVP_MD *ossl_evp_md_fetch(VALUE,volatile VALUE *);
void ossl_bin2hex(const unsigned char *,char *,size_t);
_Noreturn void ossl_raise(VALUE,const char *,...);
void ossl_clear_error(void);
void Init_ossl_hmac(void);
void hc_seed_helpers(VALUE,VALUE,ID);
#endif
