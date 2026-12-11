def identity(x)
  x.freeze
end

def make_int_hash
  { k: 7 }
end

b = identity({ k: "text" })
a = identity(make_int_hash)
puts a[:k]
puts b[:k]
