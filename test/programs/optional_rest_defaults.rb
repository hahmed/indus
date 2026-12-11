def optional_rest(first = "first", second = nil, *rest)
  puts first
  puts second.nil?
  puts rest.length
end

optional_rest
optional_rest("given")
optional_rest("both", false, "extra")
