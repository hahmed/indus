# Core routines written in the Indus subset and compiled into every program.
# Testable with plain Ruby: `ruby -r ./lib/indus/rt/core.rb`.


# Float#to_s: the shortest decimal that parses back to the same double.
# Tries 1..17 significant digits; digits come from scaling by a power of ten
# and truncating. Ruby's format: fixed for 1e-4 <= |f| < 1e16, else d.ddde+XX.
# 10.0**k. Exact for 0 <= k <= 22; beyond that by squaring, which is within a
# few ulps -- enough for the round-trip test except at extreme exponents
# (a known limit of this approach without big-integer arithmetic).
def __pow10(k)
  if k < 0
    return 1.0 / __pow10(0 - k)
  end
  r = 1.0
  b = 10.0
  while k > 0
    if k % 2 == 1
      r = r * b
    end
    b = b * b
    k = k / 2
  end
  r
end

# round to nearest integer, correct above 2**52 where adding 0.5 would not be
def __round_f(q)
  n = q.to_i
  if q - n.to_f >= 0.5
    n = n + 1
  end
  n
end

# decimal exponent e such that 10**e <= |f| < 10**(e+1)
def __dec_exp(f)
  e = 0
  if f >= 1.0
    while f >= 10.0
      f = f / 10.0
      e = e + 1
    end
  else
    while f < 1.0
      f = f * 10.0
      e = e - 1
    end
  end
  e
end

def __float_to_s(f)
  if f != f
    return "NaN"
  end
  if f == 0.0
    return __fbits(f) < 0 ? "-0.0" : "0.0" # the sign bit survives the compare
  end
  neg = f < 0.0
  a = neg ? 0.0 - f : f
  if a > 1.7976931348623157e308
    return neg ? "-Infinity" : "Infinity"
  end
  digits = __grisu(a)
  kexp = __grisu_k
  ds = digits.to_s
  # strip trailing zeros from the significand; e is the decimal exponent of
  # the first digit: value = 0.ds * 10**(e+1) with digits * 10**kexp
  while ds.length > 1 && ds[ds.length - 1] == "0"
    ds = ds[0, ds.length - 1]
    kexp = kexp + 1
  end
  e = digits.to_s.length + kexp - 1
  out = ""
  # Ruby: fixed notation for decpt (= e+1) in -3..15, and at decpt 16 only when
  # fractional digits remain (2660891052749272.5 is fixed, 1.0e+15 is not)
  if e >= -4 && (e < 15 || (e == 15 && ds.length > 16))
    if e >= 0
      if ds.length > e + 1
        out = ds[0, e + 1] + "." + ds[e + 1, ds.length - e - 1]
      else
        out = ds
        z = e + 1 - ds.length
        while z > 0
          out = out + "0"
          z = z - 1
        end
        out = out + ".0"
      end
    else
      out = "0."
      z = 0 - e - 1
      while z > 0
        out = out + "0"
        z = z - 1
      end
      out = out + ds
    end
  else
    out = ds[0, 1] + "." + (ds.length > 1 ? ds[1, ds.length - 1] : "0") + "e" + (e < 0 ? "-" : "+")
    ae = e < 0 ? 0 - e : e
    out = out + (ae < 10 ? "0" : "") + ae.to_s
  end
  neg ? "-" + out : out
end

# String#inspect: quotes, with \n \t \" \\ escaped
def __quote(s)
  return "nil" if __nil_str(s) # a String slot holding nil: s[100], h["missing"], a[9]
  out = "\""
  i = 0
  while i < s.length
    c = __ld8(s, i)
    if c == 10 then out = out + "\\n"
    elsif c == 9 then out = out + "\\t"
    elsif c == 13 then out = out + "\\r"
    elsif c == 27 then out = out + "\\e"
    elsif c == 12 then out = out + "\\f"
    elsif c == 11 then out = out + "\\v"
    elsif c == 8 then out = out + "\\b"
    elsif c == 7 then out = out + "\\a"
    elsif c == 34 then out = out + "\\\""
    elsif c == 92 then out = out + "\\\\"
    elsif c == 35 && i + 1 < s.length && (__ld8(s, i + 1) == 123 || __ld8(s, i + 1) == 36 || __ld8(s, i + 1) == 64) then out = out + "\\#" # #{ #$ #@
    elsif c < 32 || c == 127 then out = out + "\\x" + __hex2(c)
    elsif c >= 128
      n = __utf8_len(c)
      if n > 1 && i + n <= s.length && __utf8_valid_at(s, i, n) then out = out + s[i, n]; i = i + n - 1
      else out = out + "\\x" + __hex2(c) end
    else out = out + s[i, 1] end
    i = i + 1
  end
  out + "\""
end
# Retained until settled typing proves this cannot freeze a class-family owner.
def __bootstrap_freeze_value(value) = value

def __hex2(c) = "0123456789ABCDEF"[c >> 4] + "0123456789ABCDEF"[c & 15]
# a well-formed UTF-8 sequence of n bytes at i (lead byte already read)
def __utf8_valid_at(s, i, n)
  k = 1
  while k < n
    return false if (__ld8(s, i + k) & 192) != 128
    k = k + 1
  end
  true
end

# Tagged scalars (:dyn): to_s / inspect by tag. Tags: 0 nil, odd fixnum,
# 2 String, 4 Array, 6 Hash, 8 object, 10 bool, 12 symbol, 14 Float box.
def __dyn_to_s(v)
  t = __tag(v)
  if __same(v, 0)
    return ""
  end
  if t & 1 == 1
    return __unbox_int(v).to_s
  end
  if t == 2
    return __unbox_str(v)
  end
  if t == 14
    return __big_to_s(__unbox_big(v)) if __big_p(v)
    return __float_to_s(__unbox_float(v))
  end
  if t == 10
    return __unbox_bool(v) ? "true" : "false"
  end
  if t == 4
    return __dyn_arr_inspect(__unbox_arr(v))
  end
  if t == 12
    return __sym_name(__unbox_sym(v))
  end
  if t == 6
    return __dyn_hash_inspect(__unbox_hash(v))
  end
  "#<object>"
end

# a tagged hash's inspect: keys and values are tagged too
def __dyn_hash_inspect(h)
  out = "{"
  i = 0
  while i < __hcount(h)
    out = out + ", " if i > 0
    k = __hkey_at(h, i)
    out = out + (__dyn_sym_p(k) ? __sym_key(__unbox_sym(k)) + " " : __dyn_inspect(k) + " => ") + __dyn_inspect(__hval_at(h, i))
    i = i + 1
  end
  out + "}"
end

def __dyn_sym_p(v) = __tag(v) == 12

def __dyn_inspect(v)
  t = __tag(v)
  if __same(v, 0)
    return "nil"
  end
  if t == 2
    return __quote(__unbox_str(v))
  end
  if t == 12
    return ":" + __sym_name(__unbox_sym(v))
  end
  __dyn_to_s(v)
end

def __dyn_arr_inspect(a)
  out = "["
  i = 0
  while i < a.length
    out = out + ", " if i > 0
    out = out + __dyn_inspect(a[i])
    i = i + 1
  end
  out + "]"
end

# Operators on tagged scalars. Integer/Integer and Float mixes, String +.
# Anything else traps: a wrong answer is worse than a refusal.
def __dyn_num(v)
  t = __tag(v)
  if t & 1 == 1
    return __unbox_int(v).to_f
  end
  if t == 14
    return __big_to_f(__unbox_big(v)) if __big_p(v)
    return __unbox_float(v)
  end
  __trap
  0.0
end

def __dyn_both_int(a, b)
  (__tag(a) & 1 == 1) && (__tag(b) & 1 == 1)
end

# a fixnum or a Bignum
def __dyn_intish(v) = (__tag(v) & 1 == 1) || __big_p(v)
# a Bignum result as a tagged value: a fixnum when it fits
def __box_big(r) = __big_fits_p(r) ? __box_int(__big_to_int(r)) : __box_bignum(r)
def __dyn_add(a, b)
  if __dyn_both_int(a, b)
    return __box_int(__unbox_int(a) + __unbox_int(b))
  end
  return __box_big(__big_add(__dyn_to_big(a), __dyn_to_big(b))) if __dyn_intish(a) && __dyn_intish(b)
  if __tag(a) == 4 && __tag(b) == 4
    return __box_arr(__arr_plus(__unbox_arr(a), __unbox_arr(b)))
  end
  if __tag(a) == 2 && __tag(b) == 2
    return __box_str(__unbox_str(a) + __unbox_str(b))
  end
  __box_float(__dyn_num(a) + __dyn_num(b))
end

def __dyn_sub(a, b)
  if __dyn_both_int(a, b)
    return __box_int(__unbox_int(a) - __unbox_int(b))
  end
  return __box_big(__big_sub(__dyn_to_big(a), __dyn_to_big(b))) if __dyn_intish(a) && __dyn_intish(b)
  __box_float(__dyn_num(a) - __dyn_num(b))
end

def __dyn_mul(a, b)
  if __dyn_both_int(a, b)
    return __box_int(__unbox_int(a) * __unbox_int(b))
  end
  return __box_str(__str_times(__unbox_str(a), __unbox_int(b))) if __tag(a) == 2 && __tag(b) & 1 == 1 # "s" * n
  return __box_str(__arr_join(__unbox_arr(a), __unbox_str(b))) if __tag(a) == 4 && __tag(b) == 2 # arr * sep
  return __box_arr(__arr_times(__unbox_arr(a), __unbox_int(b))) if __tag(a) == 4 && __tag(b) & 1 == 1 # arr * n
  return __box_big(__big_mul(__dyn_to_big(a), __dyn_to_big(b))) if __dyn_intish(a) && __dyn_intish(b)
  __box_float(__dyn_num(a) * __dyn_num(b))
end

def __dyn_mod(a, b)
  if __dyn_both_int(a, b)
    return __box_int(__unbox_int(a) % __unbox_int(b))
  end
  return __box_big(__big_mod(__dyn_to_big(a), __dyn_to_big(b))) if __dyn_intish(a) && __dyn_intish(b)
  __box_float(__dyn_num(a) % __dyn_num(b))
end

def __dyn_div(a, b)
  if __dyn_both_int(a, b)
    return __box_int(__unbox_int(a) / __unbox_int(b))
  end
  __box_float(__dyn_num(a) / __dyn_num(b))
end

def __dyn_eq(a, b)
  if __tag(a) == 2 && __tag(b) == 2
    return __unbox_str(a) == __unbox_str(b)
  end
  if __dyn_both_int(a, b)
    return __same(a, b)
  end
  if __big_p(a) || __big_p(b) # a Bignum against a Bignum / fixnum (exact) or a Float (by value)
    return __big_eq(__dyn_to_big(a), __dyn_to_big(b)) if (__big_p(a) || __tag(a) & 1 == 1) && (__big_p(b) || __tag(b) & 1 == 1)
    return __dyn_num(a) == __dyn_num(b) if __dyn_numeric(a) && __dyn_numeric(b)
    return false
  end
  if __dyn_numeric(a) && __dyn_numeric(b)
    return __dyn_num(a) == __dyn_num(b)
  end
  if __tag(a) == 4 && __tag(b) == 4 # arrays of tagged values: element-wise
    x = __unbox_arr(a)
    y = __unbox_arr(b)
    return false if x.length != y.length
    i = 0
    while i < x.length
      return false unless __dyn_eq(x[i], y[i])
      i = i + 1
    end
    return true
  end
  if __tag(a) == 6 && __tag(b) == 6 # hashes of tagged values: same count, every key present with an equal value
    x = __unbox_hash(a)
    y = __unbox_hash(b)
    return false if __hcount(x) != __hcount(y)
    i = 0
    while i < __hcount(x)
      k = __hkey_at(x, i)
      return false unless y.key?(k) && __dyn_eq(__hval_at(x, i), y[k])
      i = i + 1
    end
    return true
  end
  __same(a, b)
end

def __dyn_numeric(v)
  (__tag(v) & 1 == 1) || __tag(v) == 14
end

def __dyn_ne(a, b)
  !__dyn_eq(a, b)
end

def __dyn_lt(a, b)
  if __dyn_both_int(a, b)
    return __unbox_int(a) < __unbox_int(b)
  end
  return __big_cmp(__dyn_to_big(a), __dyn_to_big(b)) < 0 if __dyn_intish(a) && __dyn_intish(b)
  if __tag(a) == 2 && __tag(b) == 2
    return __unbox_str(a) < __unbox_str(b)
  end
  return __sym_name(__unbox_sym(a)) < __sym_name(__unbox_sym(b)) if __tag(a) == 12 && __tag(b) == 12 # Symbols order by name
  return __arr_cmp(__unbox_arr(a), __unbox_arr(b)) < 0 if __tag(a) == 4 && __tag(b) == 4 # arrays lexicographically
  __dyn_num(a) < __dyn_num(b)
end

def __dyn_le(a, b)
  if __dyn_both_int(a, b)
    return __unbox_int(a) <= __unbox_int(b)
  end
  if __tag(a) == 2 && __tag(b) == 2
    return __unbox_str(a) <= __unbox_str(b)
  end
  return __sym_name(__unbox_sym(a)) <= __sym_name(__unbox_sym(b)) if __tag(a) == 12 && __tag(b) == 12
  return __arr_cmp(__unbox_arr(a), __unbox_arr(b)) <= 0 if __tag(a) == 4 && __tag(b) == 4
  return __big_cmp(__dyn_to_big(a), __dyn_to_big(b)) <= 0 if __dyn_intish(a) && __dyn_intish(b)
  __dyn_num(a) <= __dyn_num(b)
end

def __dyn_gt(a, b)
  __dyn_lt(b, a)
end

def __dyn_ge(a, b)
  __dyn_le(b, a)
end

# String methods, in Ruby over the byte primitives __ld8 / __st8 / __sdup.
def __str_getbyte(s, i)
  __trap if i < 0 || i >= s.length
  __ld8(s, i)
end

def __str_setbyte(s, i, v)
  __trap if i < 0 || i >= s.length
  __st8(s, i, v)
  v
end

def __str_dup(s)
  __sdup(s)
end

def __str_b(s)
  __sdup(s)
end

def __str_bytes(s)
  out = []
  i = 0
  while i < s.length
    out.push(__ld8(s, i))
    i = i + 1
  end
  out
end

def __str_match_at(s, pat, at)
  j = 0
  while j < pat.length
    return false if __ld8(s, at + j) != __ld8(pat, j)
    j = j + 1
  end
  true
end

def __str_index_from(s, pat, from)
  i = from
  last = s.length - pat.length
  while i <= last
    return i if __str_match_at(s, pat, i)
    i = i + 1
  end
  -1
end

def __str_include_p(s, pat)
  __str_index_from(s, pat, 0) >= 0
end

def __str_start_with_p(s, pat)
  return false if pat.length > s.length
  __str_match_at(s, pat, 0)
end

def __str_end_with_p(s, pat)
  return false if pat.length > s.length
  __str_match_at(s, pat, s.length - pat.length)
end

def __str_index(s, pat, from = 0)
  r = __str_index_from(s, pat, from)
  return nil if r < 0
  r
end

def __str_strip(s)
  a = 0
  b = s.length
  a = a + 1 while a < b && __str_space(__ld8(s, a))
  b = b - 1 while b > a && __str_space(__ld8(s, b - 1))
  s[a, b - a]
end

def __str_lstrip(s)
  a = 0
  a = a + 1 while a < s.length && __str_space(__ld8(s, a))
  s[a, s.length - a]
end

def __str_rstrip(s)
  b = s.length
  b = b - 1 while b > 0 && __str_space(__ld8(s, b - 1))
  s[0, b]
end

# split(","): fields between separators; trailing empty fields dropped like Ruby.
# split(" ") is awk-style: runs of whitespace, leading/trailing ignored.
def __str_split(s, sep)
  out = []
  return __str_chars(s) if sep.length == 0
  if sep == " "
    i = 0
    while i < s.length
      while i < s.length && __str_space(__ld8(s, i))
        i = i + 1
      end
      start = i
      while i < s.length && !__str_space(__ld8(s, i))
        i = i + 1
      end
      out.push(s[start, i - start]) if i > start
    end
    return out
  end
  start = 0
  i = 0
  while i <= s.length - sep.length
    if __str_match_at(s, sep, i)
      out.push(s[start, i - start])
      i = i + sep.length
      start = i
    else
      i = i + 1
    end
  end
  out.push(s[start, s.length - start])
  while out.length > 0 && out[out.length - 1].length == 0
    out.pop
  end
  out
end

def __str_space(c)
  c == 32 || c == 9 || c == 10 || c == 13
end

# gsub with a string pattern: count the matches, size the result exactly, write it once.
# No match: a copy. (The old version concatenated per match: 260 bytes of garbage a call.)
def __str_gsub(s, pat, rep)
  if pat.length == 0 # the empty pattern matches before every character and at the end
    out = __salloc(s.length + (s.length + 1) * rep.length)
    w = 0
    k = 0
    while k < s.length
      w = __str_copy_bytes(out, w, rep, 0, rep.length)
      __st8(out, w, __ld8(s, k))
      w = w + 1
      k = k + 1
    end
    __str_copy_bytes(out, w, rep, 0, rep.length)
    return out
  end
  n = 0
  i = __str_index(s, pat, 0)
  while !i.nil?
    n = n + 1
    i = __str_index(s, pat, i + pat.length)
  end
  return __sdup(s) if n == 0
  out = __salloc(s.length + n * (rep.length - pat.length))
  w = 0
  start = 0
  i = __str_index(s, pat, 0)
  while !i.nil?
    w = __str_copy_bytes(out, w, s, start, i - start)
    w = __str_copy_bytes(out, w, rep, 0, rep.length)
    start = i + pat.length
    i = __str_index(s, pat, start)
  end
  __str_copy_bytes(out, w, s, start, s.length - start)
  out
end

# bytes src[from, n] into out at w; returns the new w
def __str_copy_bytes(out, w, src, from, n)
  k = 0
  while k < n
    __st8(out, w + k, __ld8(src, from + k))
    k = k + 1
  end
  w + n
end

def __str_succ(s)
  r = __sdup(s)
  i = r.length - 1
  while i >= 0
    c = __ld8(r, i)
    if c == 122
      __st8(r, i, 97)
    elsif c == 90
      __st8(r, i, 65)
    elsif c == 57
      __st8(r, i, 48)
    else
      __st8(r, i, c + 1)
      return r
    end
    i = i - 1
  end
  # carried past the front: prepend the right first character
  c = __ld8(r, 0)
  if c == 97
    "a" + r
  elsif c == 65
    "A" + r
  else
    "1" + r
  end
end

def __str_times(s, n)
  raise(ArgumentError, "negative argument") if n < 0
  len = s.length
  out = __salloc(len * n)
  i = 0
  while i < n
    j = 0
    while j < len
      __st8(out, i * len + j, __ld8(s, j))
      j = j + 1
    end
    i = i + 1
  end
  out
end

# a tagged value where Ruby requires a String (`str << v`): unbox or trap (TypeError)
def __dyn_str(v)
  __trap if __tag(v) != 2
  __unbox_str(v)
end

# Array methods in Ruby, routed by Types.bind for a receiver typed [:arr, T]
def __arr_shift(a)
  __trap if a.length == 0
  first = a[0]
  i = 1
  while i < a.length
    a[i - 1] = a[i]
    i = i + 1
  end
  a.pop
  first
end

def __arr_reverse_bang(a)
  i = 0
  j = a.length - 1
  while i < j
    t = a[i]
    a[i] = a[j]
    a[j] = t
    i = i + 1
    j = j - 1
  end
  a
end

def __arr_empty_p(a)
  a.length == 0
end

def __arr_dup(a)
  out = []
  i = 0
  while i < a.length
    out.push(a[i])
    i = i + 1
  end
  out
end

def __arr_eq(a, b)
  return false if a.length != b.length
  i = 0
  while i < a.length
    return false if a[i] != b[i]
    i = i + 1
  end
  true
end

def __arr_inspect(a)
  return "nil" if a.nil? # a container slot never filled (a method returning nil on one path)
  out = "["
  i = 0
  while i < a.length
    out = out + ", " if i > 0
    out = out + a[i].inspect
    i = i + 1
  end
  out + "]"
end

# sort_by: a stable merge sort of the indices by key (keys computed once by the caller)
def __arr_sort_by(a, keys)
  n = a.length
  idx = Array.new(n, 0)
  tmp = Array.new(n, 0)
  i = 0
  while i < n
    idx[i] = i
    i = i + 1
  end
  width = 1
  while width < n
    lo = 0
    while lo < n
      mid = lo + width
      hi = lo + width * 2
      mid = n if mid > n
      hi = n if hi > n
      __merge_by(idx, tmp, keys, lo, mid, hi)
      lo = hi
    end
    t = idx
    idx = tmp
    tmp = t
    width = width * 2
  end
  out = Array.new(n, a[0])
  i = 0
  while i < n
    out[i] = a[idx[i]]
    i = i + 1
  end
  out
end

def __merge_by(idx, tmp, keys, lo, mid, hi)
  i = lo
  j = mid
  k = lo
  while k < hi
    if i < mid && (j >= hi || keys[idx[i]] <= keys[idx[j]])
      tmp[k] = idx[i]
      i = i + 1
    else
      tmp[k] = idx[j]
      j = j + 1
    end
    k = k + 1
  end
end

def __arr_min_by(a, keys)
  best = 0
  i = 1
  while i < a.length
    best = i if keys[i] < keys[best]
    i = i + 1
  end
  a[best]
end

def __arr_max_by(a, keys)
  best = 0
  i = 1
  while i < a.length
    best = i if keys[i] > keys[best]
    i = i + 1
  end
  a[best]
end

def __arr_sort(a)
  __arr_sort_by(a, a)
end

def __arr_min(a)
  __arr_min_by(a, a)
end

def __arr_max(a)
  __arr_max_by(a, a)
end

def __float_round(f, digits)
  m = 1.0
  i = 0
  while i < digits
    m = m * 10.0
    i = i + 1
  end
  x = f * m
  r = x >= 0.0 ? (x + 0.5).to_i : 0 - (0.0 - x + 0.5).to_i
  r.to_f / m
end

def __float_round0(f)
  f >= 0.0 ? (f + 0.5).to_i : 0 - (0.0 - f + 0.5).to_i
end

# Files. A file is a descriptor (an Integer); File.open yields it and closes it after
# the block. Paths go to libc NUL-terminated.
def __cstr(s)
  s + "\0"
end

def __file_open(path, mode)
  fd = mode == "w" ? __sys_creat(__cstr(path), 420) : __sys_open(__cstr(path), 0)
  __trap if fd < 0
  fd
end

def __file_close(fd)
  __sys_close(fd)
  0
end

def __file_delete(path)
  __sys_unlink(__cstr(path))
end

def __fd_write(fd, s)
  __sys_write(fd, s, s.length)
end

def __fd_puts(fd, s)
  __sys_write(fd, s, s.length)
  __sys_write(fd, "\n", 1) unless s.length > 0 && __ld8(s, s.length - 1) == 10
  0
end

def __fd_close(fd)
  __sys_close(fd)
end

def __fd_read_all(fd)
  out = ""
  buf = __salloc(65536)
  n = __sys_read(fd, buf, 65536)
  while n > 0
    out = out + buf[0, n]
    n = __sys_read(fd, buf, 65536)
  end
  out
end

# each_line: lines keep their newline, like Ruby
def __fd_lines(fd)
  s = __fd_read_all(fd)
  out = []
  start = 0
  i = 0
  while i < s.length
    if __ld8(s, i) == 10
      out.push(s[start, i + 1 - start])
      start = i + 1
    end
    i = i + 1
  end
  out.push(s[start, s.length - start]) if start < s.length
  out
end

def __str_byteslice(s, start, len)
  return "" if start >= s.length
  len = s.length - start if start + len > s.length
  s[start, len]
end

# String#sum: optionally keep only the requested number of low bits.
def __str_sum(s) = __str_sum1(s, 16)
def __str_sum1(s, bits)
  t = 0
  i = 0
  while i < s.bytesize
    t = t + __ld8(s, i)
    i = i + 1
  end
  return t if bits <= 0 || bits >= 63
  t & ((1 << bits) - 1)
end

# v << x on a dynamic receiver: an Array grows in place; a String yields the appended string (its home takes the result)
def __dyn_push(v, x)
  t = __tag(v)
  if t == 4
    a = __unbox_arr(v)
    a.push(x)
    return __box_arr(a) # the array may have moved as it grew: the home takes the new handle
  end
  return __box_str(__unbox_str(v) + __dyn_str(x)) if t == 2
  __trap
  v
end

def __dyn_length(v)
  t = __tag(v)
  return __unbox_str(v).length if t == 2
  return __unbox_arr(v).length if t == 4
  __trap
  0
end

# Exceptions. raise "m" is RuntimeError.new("m"); rescue matches by class.
# Object.new: an object with no state (a sentinel, a lock token). Singleton methods and
# extend on one instance are not supported: every object of a class shares its methods.
# Canonical heap-backed numeric values. Construction is a compiler-private
# operation, never Class#new/allocate; fields are immutable after publication.
class Numeric
end
class Rational < Numeric
  def numerator = @num
  def denominator = @den
  def frozen? = true
  def to_s = @num.to_s + "/" + @den.to_s
  def inspect = "(" + to_s + ")"
  def ==(other)
    if other.is_a?(Rational)
      @num == other.numerator && @den == other.denominator
    elsif other.is_a?(Integer)
      @den == 1 && @num == other
    else
      false
    end
  end
  def eql?(other)
    other.is_a?(Rational) && @num == other.numerator && @den == other.denominator
  end
  def hash = @num.hash ^ (@den.hash << 1)
  def instance_variables; __compiler_unavailable("canonical value ivar reflection unsupported"); end
  def instance_variable_get(name); __compiler_unavailable("canonical value ivar reflection unsupported"); end
  def instance_variable_defined?(name); __compiler_unavailable("canonical value ivar reflection unsupported"); end
  def instance_variable_set(name, value); __compiler_unavailable("immutable canonical value mutation unsupported"); end
end

def __rational_new2(num, den)
  raise TypeError, "Rational Integer operands required" unless num.is_a?(Integer) && den.is_a?(Integer)
  raise ZeroDivisionError, "divided by 0" if den == 0
  # Closed small-Integer ABI: refuse before abs/sign can overflow. Larger
  # operands need a separate Bignum-aware representation, not wrapped fields.
  limit = 1 << 61
  raise RangeError, "Rational operands outside supported Integer domain" if num <= -limit || num >= limit || den <= -limit || den >= limit
  if den < 0
    num = -num
    den = -den
  end
  a = num < 0 ? -num : num
  b = den
  while b != 0
    remainder = a % b
    a = b
    b = remainder
  end
  __rational_alloc(num / a, den / a)
end

class Object
end

# Canonical class identity for source extension reopenings. Native payload and
# construction are unavailable until an allocator/lifetime contract is proved.
class Time < Object
  include Comparable
end

class Exception
  def message = @message
  def initialize(message = "unhandled exception")
    @message = message
  end
  def to_s = @message
  def inspect = "#<" + self.class + ": " + @message + ">"
  def full_message = self.class + ": " + @message
  def backtrace = []
end
class ScriptError < Exception
end
class LoadError < ScriptError
  def initialize(message = nil)
    @message = message.nil? ? self.class.to_s : message.to_s
  end
  def path = nil
end
class NotImplementedError < ScriptError
end
class NoMemoryError < Exception
end
class StandardError < Exception
  def initialize(message = "unhandled exception")
    @message = message
  end
  def to_s = @message
  def inspect = "#<" + self.class + ": " + @message + ">"
  def full_message = self.class + ": " + @message
  def backtrace = []
end
class RuntimeError < StandardError
end
class ArgumentError < StandardError
end
class TypeError < StandardError
end
class ZeroDivisionError < StandardError
end
class IndexError < StandardError
end
class KeyError < IndexError
end
class NameError < StandardError
end
class LocalJumpError < StandardError
end
class FrozenError < RuntimeError
end
class SyntaxError < ScriptError
end
class EncodingError < StandardError
end
# Strings here are byte strings read as UTF-8; an Encoding is a name. force_encoding / encode keep the bytes.
class Encoding
  def initialize(name) = @name = name
  def name = @name
  def to_s = @name
  def inspect = "#<Encoding:" + @name + ">"
  def ==(o) = o.is_a?(Encoding) && @name == o.name
  def ascii_compatible? = @name != "UTF-16LE" && @name != "UTF-16BE" && @name != "UTF-32LE" && @name != "UTF-32BE" && @name != "UTF-16" && @name != "UTF-32"
  def dummy? = @name == "UTF-16" || @name == "UTF-32"
end
def __encoding_of(name) = Encoding.new(__encoding_canonical(name))
def __encoding_canonical(name)
  u = name.upcase
  return "UTF-8" if u == "UTF-8" || u == "UTF8"
  return "US-ASCII" if u == "US-ASCII" || u == "ASCII"
  return "ASCII-8BIT" if u == "ASCII-8BIT" || u == "BINARY"
  name
end
def __str_encoding(s) = Encoding.new("UTF-8")
def __str_force_encoding(s, e) = s
def __str_encode(s, e) = s
def __str_encode0(s) = s
def __str_b(s) = s
def __str_valid_encoding_p(s) = true
def __str_ascii_only_p(s) = __ascii_p(s)
def __str_unicode_normalize(s) = s
def __str_scrub(s) = s
class RegexpError < StandardError
end
class RangeError < StandardError
end
class FloatDomainError < RangeError
end
module Math
  class DomainError < StandardError
  end
end
# catch/throw ride on the exception machinery: throw raises this, catch rescues it by tag
class IndusThrow < StandardError
  attr_reader :tag, :value
  def initialize(tag, value)
    @tag = tag
    @value = value
    @message = "uncaught throw"
  end
end
class StopIteration < IndexError
end
class FrozenError < RuntimeError
end
class IOError < StandardError
end
class NoMethodError < NameError
end

# nothing rescued it: Ruby prints the message to stderr and exits 1
# A conditional unavailable native body must refuse uncatchably, rather than
# fabricate a Ruby exception/result. Direct unavailable calls still refuse at
# compilation; only a runtime singleton-tombstone fallback uses this helper.
def __native_fatal_unavailable(message)
  __fd_write(2, message + "\n")
  __sys_exit(1)
  0
end

def __uncaught(e)
  $stderr.puts e.message
  __sys_exit(1)
  0
end

def __num_spaceship(a, b)
  return -1 if a < b
  return 1 if a > b
  0
end

def __str_spaceship(a, b)
  return -1 if a < b
  return 1 if a > b
  0
end

# Comparable: everything from <=>. Compiled into each class that includes it.
module Comparable
  def <(other) = (self <=> other) < 0
  def <=(other) = (self <=> other) <= 0
  def >(other) = (self <=> other) > 0
  def >=(other) = (self <=> other) >= 0
  def ==(other) = (self <=> other) == 0
  def between?(lo, hi) = self >= lo && self <= hi
  def clamp(lo, hi)
    return lo if (self <=> lo) < 0
    return hi if (self <=> hi) > 0
    self
  end
end

def __num_even_p(n) = n % 2 == 0
def __num_odd_p(n) = n % 2 != 0
def __num_abs(n) = n < 0 ? 0 - n : n
def __num_zero_p(n) = n == 0

def __arr_sum(a)
  t = 0
  i = 0
  while i < a.length
    t = t + a[i]
    i = i + 1
  end
  t
end
# floats: Kahan-Babuska compensated summation (what CRuby does), so [0.1, 0.2, 0.3].sum is 0.6
def __arr_sum_f(a)
  t = 0.0
  c = 0.0
  i = 0
  while i < a.length
    x = a[i]
    s = t + x
    ta = t < 0.0 ? 0.0 - t : t
    xa = x < 0.0 ? 0.0 - x : x
    if ta >= xa then c = c + ((t - s) + x) else c = c + ((x - s) + t) end
    t = s
    i = i + 1
  end
  t + c
end

def __arr_uniq(a)
  out = []
  i = 0
  while i < a.length
    j = 0
    seen = false
    while j < out.length
      seen = true if out[j] == a[i]
      j = j + 1
    end
    out.push(a[i]) unless seen
    i = i + 1
  end
  out
end

def __arr_include_p(a, x)
  i = 0
  while i < a.length
    return true if a[i] == x
    i = i + 1
  end
  false
end

def __arr_index(a, x)
  i = 0
  while i < a.length
    return i if a[i] == x
    i = i + 1
  end
  nil
end

def __arr_reverse(a)
  out = []
  i = a.length - 1
  while i >= 0
    out.push(a[i])
    i = i - 1
  end
  out
end

def __arr_first(a) = a[0]
def __arr_last(a) = a[a.length - 1]

def __arr_take(a, n)
  out = []
  i = 0
  while i < n && i < a.length
    out.push(a[i])
    i = i + 1
  end
  out
end

def __arr_join(a, sep)
  out = ""
  i = 0
  while i < a.length
    out = out + sep if i > 0
    e = a[i]
    if __is_dyn(e) && __dyn_arr_p(e) then out = out + __arr_join(__dyn_arr(e), sep) # nested arrays join recursively
    else out = out + e.to_s end
    i = i + 1
  end
  out
end

def __str_reverse(s)
  out = __salloc(s.length)
  i = 0
  w = s.length
  while i < s.length
    n = __utf8_len(__ld8(s, i)) # a multibyte character keeps its byte order
    n = s.length - i if i + n > s.length
    w = w - n
    k = 0
    while k < n
      __st8(out, w + k, __ld8(s, i + k))
      k = k + 1
    end
    i = i + n
  end
  out
end

def __str_upcase(s)
  out = __sdup(s)
  i = 0
  while i < out.length
    c = __ld8(out, i)
    __st8(out, i, c - 32) if c >= 97 && c <= 122
    i = i + 1
  end
  out
end

def __str_downcase(s)
  out = __sdup(s)
  i = 0
  while i < out.length
    c = __ld8(out, i)
    __st8(out, i, c + 32) if c >= 65 && c <= 90
    i = i + 1
  end
  out
end

def __str_capitalize(s)
  out = __str_downcase(s)
  if out.length > 0
    c = __ld8(out, 0)
    __st8(out, 0, c - 32) if c >= 97 && c <= 122
  end
  out
end

# tr with single characters or simple sets (no ranges yet)
# "a-y" in a tr set: the range expanded; a leading ^ negates (characters NOT in the set map to to's last)
def __tr_expand(set)
  out = ""
  i = 0
  while i < set.length
    c = __ld8(set, i)
    if i + 2 < set.length && __ld8(set, i + 1) == 45 # a-z
      hi = __ld8(set, i + 2)
      while c <= hi
        out = out + c.chr
        c = c + 1
      end
      i = i + 3
    else
      out = out + set[i, 1]
      i = i + 1
    end
  end
  out
end
def __str_tr(s, from, to)
  if from.length > 0 && __ld8(from, 0) == 94 && from.length > 1 # ^set: everything not in the set
    keep = __tr_expand(from[1, from.length - 1])
    last = to.length > 0 ? __ld8(to, to.length - 1) : 32
    out = __sdup(s)
    i = 0
    while i < out.length
      __st8(out, i, last) unless __str_include_p(keep, out[i, 1])
      i = i + 1
    end
    return out
  end
  from = __tr_expand(from)
  to = __tr_expand(to)
  out = __sdup(s)
  i = 0
  while i < out.length
    j = 0
    while j < from.length
      if __ld8(out, i) == __ld8(from, j)
        __st8(out, i, __ld8(to, j < to.length ? j : to.length - 1))
        j = from.length
      end
      j = j + 1
    end
    i = i + 1
  end
  out
end

# one element per UTF-8 character: the lead byte says how many bytes follow
def __utf8_len(b) = b < 128 ? 1 : (b >= 240 ? 4 : (b >= 224 ? 3 : (b >= 192 ? 2 : 1)))
def __str_chars(s)
  out = []
  i = 0
  while i < s.length
    n = __utf8_len(__ld8(s, i))
    n = s.length - i if i + n > s.length
    out.push(s[i, n])
    i = i + n
  end
  out
end

def __str_sub(s, pat, rep)
  at = __str_index_from(s, pat, 0)
  return __sdup(s) if at < 0
  s[0, at] + rep + s[at + pat.length, s.length - at - pat.length]
end

# a tr-style character set ("a-z", "^aeiou", "lo"): is byte c in it?
def __charset_p(set, c)
  neg = set.length > 1 && __ld8(set, 0) == 94
  body = __tr_expand(neg ? set[1, set.length - 1] : set)
  found = false
  j = 0
  while j < body.length
    found = true if __ld8(body, j) == c
    j = j + 1
  end
  neg ? !found : found
end
def __str_count(s, set)
  n = 0
  i = 0
  while i < s.length
    n = n + 1 if __charset_p(set, __ld8(s, i))
    i = i + 1
  end
  n
end

def __str_ljust1(s, w) = __str_ljust(s, w, " ")
def __str_rjust1(s, w) = __str_rjust(s, w, " ")
def __str_center1(s, w) = __str_center(s, w, " ")

def __str_ljust(s, w, pad)
  out = __sdup(s)
  out = out + pad while out.length < w
  out
end

def __str_rjust(s, w, pad)
  out = __sdup(s)
  out = pad + out while out.length < w
  out
end

# center: total padding split left/right (left gets the smaller half), each side cycles through pad
def __str_center(s, w, pad)
  return __sdup(s) if w <= s.length || pad.length == 0
  total = w - s.length
  left = total / 2
  right = total - left
  __str_pad_n(pad, left) + s + __str_pad_n(pad, right)
end
def __str_pad_n(pad, n)
  out = ""
  i = 0
  while out.length < n
    out = out + pad[i % pad.length]
    i = i + 1
  end
  out
end

# Symbols are small integers at run time; SYMBOL_NAMES (built at the top of main) has their names
def __sym_name(id) = SYMBOL_NAMES[id]
def __sym_inspect(id) = __sym_plain_p(SYMBOL_NAMES[id]) ? ":" + SYMBOL_NAMES[id] : ":" + __quote(SYMBOL_NAMES[id])
# a symbol name that prints bare: an identifier (with ? ! = suffix), an operator, or an ivar/global/const
def __sym_plain_p(s)
  return false if s.length == 0
  return true if s == "+" || s == "-" || s == "*" || s == "/" || s == "%" || s == "**" || s == "==" || s == "!=" || s == "<" || s == "<=" || s == ">" || s == ">=" || s == "<=>" || s == "<<" || s == ">>" || s == "[]" || s == "[]=" || s == "!" || s == "=~" || s == "&" || s == "|" || s == "^" || s == "~" || s == "+@" || s == "-@" || s == "==="
  i = 0
  i = i + 1 if __ld8(s, 0) == 36 # $
  i = i + 1 if __ld8(s, i) == 64 # @
  i = i + 1 if __ld8(s, i) == 64
  return false if i >= s.length
  c = __ld8(s, i)
  return false unless (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c == 95 || c >= 128
  i = i + 1
  while i < s.length
    c = __ld8(s, i)
    if (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 95 || c >= 128 then i = i + 1
    elsif (c == 63 || c == 33 || c == 61) && i == s.length - 1 then return true
    else return false end
  end
  true
end
# a symbol as a hash key: `name:` when it is a plain identifier (optionally ending in ? or !), else `"name":`
def __sym_key(id)
  s = SYMBOL_NAMES[id]
  return "\"" + s + "\":" if s.length == 0
  i = 0
  ok = true
  while i < s.length
    c = __ld8(s, i)
    ident = (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c == 95 || (c >= 48 && c <= 57 && i > 0) || c >= 128
    last = i == s.length - 1 && (c == 63 || c == 33)
    ok = false unless ident || last
    i = i + 1
  end
  ok ? s + ":" : "\"" + s + "\":"
end

def __hash_values(h)
  out = []
  i = 0
  while i < __hcount(h)
    out.push(__hval_at(h, i))
    i = i + 1
  end
  out
end

def __hash_fetch(h, k)
  raise(KeyError, "key not found") unless __hkey_p(h, k)
  h[k]
end

def __hash_key_p(h, k) = __hkey_p(h, k)
def __hash_has_key_p(h, k) = __hkey_p(h, k)
def __hash_include_p(h, k) = __hkey_p(h, k)
def __hash_empty_p(h) = __hcount(h) == 0

# unbox-or-trap for a tagged value used as one builtin kind
def __dyn_int(v)
  __trap if __tag(v) & 1 != 1
  __unbox_int(v)
end
def __dyn_arr(v)
  __trap if __tag(v) != 4
  __unbox_arr(v)
end

# a nullable integer (:int?) carries nil as the most negative word
def __opt_inspect(v)
  v == -9223372036854775808 ? "nil" : v.to_s
end
def __opt_to_s(v)
  v == -9223372036854775808 ? "" : v.to_s
end
def __opt_inspect(v) = v == -9223372036854775808 ? "nil" : v.to_s
def __opt_class_name(v) = v == -9223372036854775808 ? "NilClass" : "Integer"

def __class_name(id) = CLASS_NAMES[id]
def __obj_default_inspect(id) = "#<" + CLASS_NAMES[id] + ">"

def __raise_zero_div
  raise ZeroDivisionError, "divided by 0"
end

def __dyn_arr_p(v) = __tag(v) == 4

def __dyn_float(v)
  __trap if __tag(v) != 14
  __unbox_float(v)
end
def __dyn_hash(v)
  __trap if __tag(v) != 6
  __unbox_hash(v)
end

def __dyn_sym(v)
  __trap if __tag(v) != 12
  __unbox_sym(v)
end

# the class name of a tagged value, by tag; objects carry their class id in word 0
def __dyn_class_name(v)
  t = __tag(v)
  return "Integer" if t & 1 == 1
  return "NilClass" if __same(v, 0)
  return "String" if t == 2
  return "Array" if t == 4
  return "Hash" if t == 6
  return "Symbol" if t == 12
  return "Integer" if t == 14 && __big_p(v)
  return "Float" if t == 14
  return (__unbox_bool(v) ? "TrueClass" : "FalseClass") if t == 10
  __class_name(__ld(__unbox_obj_addr(v)))
end

# a String's Symbol: symbols are ids assigned at compile time, so only names the program
# spells somewhere exist; anything else traps (a dynamic symbol the program never wrote)
def __str_to_sym(s)
  i = 1
  while i < SYMBOL_NAMES.length
    return __sym_of_id(i) if SYMBOL_NAMES[i] == s
    i = i + 1
  end
  # a name the program never spelled as a literal: intern it now (the table is a global array)
  __sym_of_id(__intern(__sdup(s)))
end

# s[i] = str: bytes replaced in place when the lengths match (one byte for one byte);
# a different length rebuilds the string's bytes (the handle is kept when it fits)
# s[i] = v on a String (a tagged receiver or index goes through __dyn_idx_set first, which
# unboxes: no representation is mixed inside here)
def __str_set_at(s, i, v)
  __str_set_bytes_i(s, i, v)
  s
end

def __str_set_bytes_i(s, i, v)
  i = s.length + i if i < 0
  __trap if i < 0 || i >= s.length
  if v.length == 1
    __st8(s, i, v.ord)
    return s
  end
  rest = s[i + 1, s.length - i - 1]
  head = s[0, i]
  rebuilt = head + v + rest
  __str_replace_bytes(s, rebuilt)
  s
end

# s takes rebuilt's bytes; traps when they do not fit s's capacity (no in-place growth of a
# string whose handle others hold)
def __str_replace_bytes(s, rebuilt)
  __trap if rebuilt.length > __ld(__handle(s) - 16)
  i = 0
  while i < rebuilt.length
    __st8(s, i, rebuilt[i].ord)
    i = i + 1
  end
  __st(__handle(s) - 8, rebuilt.length)
  s
end

# v[i] on a tagged value with an integer index: a bit, a string's/symbol's character, an array's element, or a hash key
def __dyn_idx(v, i)
  t = __tag(v)
  if (t & 1) == 1
    n = __unbox_int(v)
    return __box_int(0) if i < 0
    return __box_int(n < 0 ? 1 : 0) if i >= 64
    return __box_int((n >> i) & 1)
  end
  return __box_str(__unbox_str(v)[i]) if t == 2
  return __unbox_arr(v)[i] if t == 4
  return __unbox_hash(v)[__box_int(i)] if t == 6
  return __box_str(__sym_name(__unbox_sym(v))[i]) if t == 12
  __trap
  v
end

# v[i] = x on a tagged value: the string's byte(s), or the array's slot. Returns the container
# (the lowering rebinds the receiver's home to the result, as every []= does)
def __dyn_idx_set(v, i, x)
  t = __tag(v)
  if t == 2
    __str_set_at(__unbox_str(v), i, __dyn_str(x))
    return v
  end
  if t == 4
    a = __unbox_arr(v)
    __trap if i >= a.length # growth through a tagged handle would not be seen by its holders
    a[i] = x
    return v
  end
  __trap
  v
end


# dup of a tagged value: strings and arrays are copied, everything else is itself
def __dyn_dup(v)
  t = __tag(v)
  return __box_str(__str_dup(__unbox_str(v))) if t == 2
  return __box_arr(__arr_dup(__unbox_arr(v))) if t == 4
  v
end

# v[k] with a tagged key: an integer key indexes a string or array, anything else looks up a hash
def __dyn_idx_dyn(v, k)
  return __dyn_idx(v, __unbox_int(k)) if __tag(k) & 1 == 1
  __trap if __tag(v) != 6
  __unbox_hash(v)[k]
end
def __dyn_idx_set_dyn(v, k, x)
  return __dyn_idx_set(v, __unbox_int(k), x) if __tag(k) & 1 == 1
  __trap if __tag(v) != 6
  h = __unbox_hash(v)
  h[k] = x
  v
end

def __dyn_to_i(v)
  t = __tag(v)
  return __unbox_int(v) if t & 1 == 1
  return __unbox_str(v).to_i if t == 2
  __trap if t == 14 && __big_p(v) # RangeError in Ruby: bignum too big to convert into 'long'
  return __unbox_float(v).to_i if t == 14
  return 0 if __same(v, 0)
  __trap
  0
end
def __dyn_to_f(v)
  t = __tag(v)
  return __unbox_int(v).to_f if t & 1 == 1
  return __unbox_str(v).to_f if t == 2
  return __big_to_f(__unbox_big(v)) if t == 14 && __big_p(v)
  return __unbox_float(v) if t == 14
  __trap
  0.0
end

# the Symbol for a name the program spells somewhere, or -1 (respond_to? of an unknown name)
def __str_to_sym_q(s)
  i = 1
  while i < SYMBOL_NAMES.length
    return __sym_of_id(i) if SYMBOL_NAMES[i] == s
    i = i + 1
  end
  __sym_of_id(0)
end

# split(sep, limit): a negative limit keeps trailing empty fields; a positive one caps the pieces
def __str_split2(s, sep, limit)
  return __str_split(s, sep) if limit == 0
  out = []
  if sep == " " # awk-style with a limit: fields on whitespace runs, the last piece is the untouched remainder
    i = 0
    while i < s.length
      while i < s.length && __str_space(__ld8(s, i))
        i = i + 1
      end
      return out if i >= s.length
      if limit > 0 && out.length == limit - 1
        out.push(s[i, s.length - i])
        return out
      end
      start = i
      while i < s.length && !__str_space(__ld8(s, i))
        i = i + 1
      end
      out.push(s[start, i - start])
    end
    return out
  end
  start = 0
  i = 0
  while i <= s.length - sep.length && sep.length > 0
    if limit > 0 && out.length == limit - 1
      i = s.length
    elsif __str_match_at(s, sep, i)
      out.push(s[start, i - start])
      i = i + sep.length
      start = i
    else
      i = i + 1
    end
  end
  out.push(s[start, s.length - start])
  out
end

# Float#%: floored modulo, the sign of the divisor (3.7 % 1 = 0.7, -3.7 % 1 = 0.3)
def __float_mod(a, b)
  fl = __num_floor(a / b)
  a - b * fl.to_f
end
def __float_divmod(a, b)
  q = __num_floor(a / b)
  [q, a % b]
end
def __float_floor1(f, digits)
  m = 1.0
  i = 0
  while i < digits
    m = m * 10.0
    i = i + 1
  end
  __num_floor(f * m).to_f / m
end
def __float_ceil1(f, digits)
  m = 1.0
  i = 0
  while i < digits
    m = m * 10.0
    i = i + 1
  end
  __num_ceil(f * m).to_f / m
end
# round(-n) on a Float: an Integer, to tens / hundreds
def __float_round_neg(f, digits)
  m = 1
  i = 0
  while i < 0 - digits
    m = m * 10
    i = i + 1
  end
  __float_round0(f / m.to_f) * m
end

# Integer#<< / >> with a count not known at compile time: a negative count shifts the other way;
# a left shift that would not fit 63 bits traps (a Bignum result is not supported here)
def __int_shl(a, n)
  return __int_shr(a, 0 - n) if n < 0
  return (a == 0 ? 0 : __trap_shift) if n >= 64
  r = __shl_raw(a, n)
  __trap_shift if __shr_raw(r, n) != a
  r
end
def __int_shr(a, n)
  return __int_shl(a, 0 - n) if n < 0
  return (a < 0 ? -1 : 0) if n >= 64
  __shr_raw(a, n)
end
def __trap_shift
  __trap
  0
end

# a reflective class's ivar table: [sym_id, index, sym_id, index, ...]; the field index of a name, -1 when absent
# layout: [n_static_pairs, spares_used, sym, idx, sym, idx, ...] with room for the spares behind the static pairs
def __ivtab_end(tab) = 2 + 2 * (tab[0] + tab[1])
def __ivtab_index(tab, sym)
  i = 2
  stop = __ivtab_end(tab)
  while i < stop
    return tab[i + 1] if tab[i] == __sym_id(sym)
    i = i + 2
  end
  -1
end
# instance_variable_set of a name the class has not seen: the next spare slot (tab[1] counts the spares used; slots
# spare_base.. are the spares), or a trap when they are gone
def __ivtab_claim(tab, sym, spare_base, nspares)
  used = tab[1]
  __ivar_overflow(sym) if used >= nspares
  at = __ivtab_end(tab)
  tab[1] = used + 1
  tab[at] = __sym_id(sym)
  tab[at + 1] = spare_base + used
  spare_base + used
end
def __ivar_overflow(sym)
  raise NameError, "instance variable " + __sym_name(sym) + ": this class has no spare field left (4 per reflective class)"
end

# Kernel#Integer(str): strict -- optional sign, 0x/0b/0o prefixes, underscores between digits; anything else is ArgumentError
def __kernel_integer(s) = __kernel_integer_base(s, 0)

def __kernel_integer_base(input, radix)
  raise ArgumentError, "invalid radix " + radix.to_s unless radix == 0 || (radix >= 2 && radix <= 36)
  s = input.strip
  i = 0
  neg = false
  if i < s.length && (s[i] == "-" || s[i] == "+")
    neg = s[i] == "-"
    i = i + 1
  end
  base = radix == 0 ? 10 : radix
  if i + 1 < s.length && s[i] == "0"
    c = s[i + 1]
    prefix = 0
    if c == "x" || c == "X" then prefix = 16
    elsif c == "b" || c == "B" then prefix = 2
    elsif c == "o" || c == "O" then prefix = 8
    elsif c == "d" || c == "D" then prefix = 10
    end
    if prefix != 0 && (radix == 0 || radix == prefix)
      base = prefix
      i = i + 2
    elsif radix == 0
      base = 8
    end
  end
  raise ArgumentError, "invalid value for Integer(): " + s.inspect if i >= s.length
  n = 0
  last_us = true
  while i < s.length
    c = s[i]
    if c == "_"
      raise ArgumentError, "invalid value for Integer(): " + s.inspect if last_us
      last_us = true
    else
      d = __digit_value(c)
      raise ArgumentError, "invalid value for Integer(): " + s.inspect if d < 0 || d >= base
      n = n * base + d
      last_us = false
    end
    i = i + 1
  end
  raise ArgumentError, "invalid value for Integer(): " + s.inspect if last_us
  neg ? -n : n
end
def __digit_value(c)
  o = c.ord
  return o - 48 if o >= 48 && o <= 57
  return o - 87 if o >= 97 && o <= 122
  return o - 55 if o >= 65 && o <= 90
  -1
end

# an arithmetic operand of the wrong kind: Ruby's TypeError, message by the operand's class
def __raise_coerce(what, into)
  raise TypeError, what + " can't be coerced into " + into
end
def __raise_local_jump(msg) = raise(LocalJumpError, msg)
def __raise_type_error(msg) = raise(TypeError, msg)
def __raise_no_method(msg) = raise(NoMethodError, msg)
def __raise_index_error(msg) = raise(IndexError, msg)
def __raise_arg_error(msg) = raise(ArgumentError, msg)
def __raise_frozen(msg) = raise(FrozenError, msg)
def __raise_name_error(msg)
  raise NameError, msg
end
def __raise_no_implicit(what)
  raise TypeError, "no implicit conversion of " + what + " into String"
end
def __raise_no_conversion(into)
  raise TypeError, "no implicit conversion of nil into " + into
end

# the bang variants: the non-bang result written into s's bytes (never longer than s), nil when nothing changed
def __str_bang_apply(s, r)
  return nil if r == s
  __str_replace_bytes(s, r)
  s
end
def __str_chomp_bang(s) = __str_bang_apply(s, __str_chomp(s))
def __str_chomp_bang1(s, suffix) = __str_bang_apply(s, __str_chomp1(s, suffix))
def __str_chop_bang(s) = s.length == 0 ? nil : __str_bang_apply(s, __str_chop(s))
def __str_strip_bang(s) = __str_bang_apply(s, __str_strip(s))
def __str_lstrip_bang(s) = __str_bang_apply(s, __str_lstrip(s))
def __str_rstrip_bang(s) = __str_bang_apply(s, __str_rstrip(s))
def __str_squeeze_bang(s) = __str_bang_apply(s, __str_squeeze(s))
def __str_squeeze_bang1(s, set) = __str_bang_apply(s, __str_squeeze1(s, set))
def __str_delete_bang(s, chars) = __str_bang_apply(s, __str_delete(s, chars))
def __str_tr_bang(s, from, to) = __str_bang_apply(s, __str_tr(s, from, to))
def __str_downcase_bang(s) = __str_bang_apply(s, __str_downcase(s))
def __str_upcase_bang(s) = __str_bang_apply(s, __str_upcase(s))
def __str_swapcase_bang(s) = __str_bang_apply(s, __str_swapcase(s))
def __str_capitalize_bang(s) = __str_bang_apply(s, __str_capitalize(s))
def __str_delete_prefix_bang(s, p) = __str_bang_apply(s, __str_delete_prefix(s, p))
def __str_delete_suffix_bang(s, p) = __str_bang_apply(s, __str_delete_suffix(s, p))
def __str_reverse_bang(s) = (__str_replace_bytes(s, __str_reverse(s)); s)
def __str_succ_bang(s)
  r = __str_succ(s)
  __trap if r.length > __ld(__handle(s) - 16)
  __str_replace_bytes(s, r)
  s
end
def __str_next_bang(s) = __str_succ_bang(s)
# sub!/gsub! with string patterns: the replacement may lengthen the string -- only when it fits the capacity
def __str_sub_bang(s, pat, rep)
  return nil unless __str_include_p(s, pat)
  r = __str_sub(s, pat, rep)
  __trap if r.length > __ld(__handle(s) - 16)
  __str_replace_bytes(s, r)
  s
end
def __str_gsub_bang(s, pat, rep)
  return nil unless __str_include_p(s, pat)
  r = __str_gsub(s, pat, rep)
  __trap if r.length > __ld(__handle(s) - 16)
  __str_replace_bytes(s, r)
  s
end
# tr_s: tr, then runs of translated characters squeezed to one
def __str_tr_s(s, from, to)
  t = __str_tr(s, from, to)
  out = ""
  i = 0
  prev = -1
  while i < t.length
    c = __ld8(t, i)
    changed = __ld8(s, i) != c
    out = out + t[i] unless changed && c == prev
    prev = changed ? c : -1
    i = i + 1
  end
  out
end
def __str_tr_s_bang(s, from, to) = __str_bang_apply(s, __str_tr_s(s, from, to))
def __str_clear(s) = (__st(__handle(s) - 8, 0); s)
# slice!(i) / slice!(i, len): removes and returns the part
def __str_slice_bang1(s, i)
  i = s.length + i if i < 0
  return nil if i < 0 || i >= s.length
  r = s[i]
  __str_replace_bytes(s, s[0, i] + s[i + 1, s.length - i - 1])
  r
end
def __str_slice_bang2(s, start, len)
  start = s.length + start if start < 0
  return nil if start < 0 || start > s.length || len < 0
  len = s.length - start if start + len > s.length
  r = s[start, len]
  __str_replace_bytes(s, s[0, start] + s[start + len, s.length - start - len])
  r
end
# byte-position searches: positions here are bytes already
def __str_byteindex(s, sub, from = 0) = __str_index(s, sub, from)
def __str_byterindex(s, sub) = __str_rindex(s, sub)
def __str_bytesplice(s, start, len, v)
  r = s[0, start] + v + s[start + len, s.length - start - len]
  __trap if r.length > __ld(__handle(s) - 16)
  __str_replace_bytes(s, r)
  s
end
def __str_append_as_bytes(s, v) = (s << v; s)
# case methods with an option (:ascii, :turkic, :lithuanian; :fold only for downcase): the mapping here is ASCII
def __str_case_opt(opt, fold_ok)
  raise(ArgumentError, "option :fold only allowed for downcasing") if opt == :fold && !fold_ok
  raise(ArgumentError, "invalid option") unless opt == :ascii || opt == :turkic || opt == :lithuanian || opt == :fold
end
def __str_downcase1(s, opt) = (__str_case_opt(opt, true); __str_downcase(s))
def __str_upcase1(s, opt) = (__str_case_opt(opt, false); __str_upcase(s))
def __str_swapcase1(s, opt) = (__str_case_opt(opt, false); __str_swapcase(s))
def __str_capitalize1(s, opt) = (__str_case_opt(opt, false); __str_capitalize(s))
def __str_downcase_bang1(s, opt) = (__str_case_opt(opt, true); __str_downcase_bang(s))
def __str_upcase_bang1(s, opt) = (__str_case_opt(opt, false); __str_upcase_bang(s))
def __str_swapcase_bang1(s, opt) = (__str_case_opt(opt, false); __str_swapcase_bang(s))
def __str_capitalize_bang1(s, opt) = (__str_case_opt(opt, false); __str_capitalize_bang(s))
def __str_scrub_bang(s) = nil
def __str_scrub1(s, rep) = s
def __str_getbyte(s, i)
  i = s.length + i if i < 0
  return nil if i < 0 || i >= s.length
  __ld8(s, i)
end
def __str_setbyte(s, i, b)
  i = s.length + i if i < 0
  raise(IndexError, "index out of string") if i < 0 || i >= s.length
  __st8(s, i, b & 255)
  b
end
# round(half: :even / :down / :up) on a Float (digits 0) and an Integer (round(-n, half:))
def __float_round_half(f, mode)
  fl = __num_floor(f)
  diff = f - fl.to_f
  return fl if diff < 0.5
  return fl + 1 if diff > 0.5
  return (fl % 2 == 0 ? fl : fl + 1) if mode == :even
  return fl if mode == :down
  f >= 0.0 ? fl + 1 : fl
end
def __num_round_half(n, d, mode)
  return n if d >= 0
  m = __num_pow10(0 - d)
  q = n / m
  r = n - q * m
  twice = r * 2
  return q * m if twice < m
  return (q + 1) * m if twice > m
  return ((q % 2 == 0) ? q : q + 1) * m if mode == :even
  return q * m if mode == :down
  n >= 0 ? (q + 1) * m : q * m
end
def __num_coerce_f(a, b) = [b, a.to_f]
def __num_truncate1(f, digits)
  m = 1.0
  i = 0
  while i < digits
    m = m * 10.0
    i = i + 1
  end
  (f * m).to_i.to_f / m
end
# floor(-n) / ceil(-n) / truncate(-n) on a Float: an Integer, to tens / hundreds
def __float_floor_neg(f, digits)
  m = __num_pow10(0 - digits)
  __num_floor(f / m.to_f) * m
end
def __float_ceil_neg(f, digits)
  m = __num_pow10(0 - digits)
  __num_ceil(f / m.to_f) * m
end
def __float_truncate_neg(f, digits)
  m = __num_pow10(0 - digits)
  (f / m.to_f).to_i * m
end
def __num_truncate_int(n, d)
  return n if d >= 0
  m = __num_pow10(0 - d)
  (n / m) * m + (n < 0 && n % m != 0 ? m : 0)
end
