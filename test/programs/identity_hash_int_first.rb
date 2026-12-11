def identity(x)
  x.freeze
end

def make_str_hash
  { k: "text" }
end

a = identity({ k: 7 })
b = identity(make_str_hash)
puts a[:k]
puts b[:k]
