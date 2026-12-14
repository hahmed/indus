def inner_cleanup(name)
  handle = "inner:#{name}"
  puts "open:#{handle}"
  raise ArgumentError, "fatal-query"
ensure
  puts "close:#{handle}"
end

def outer_cleanup
  conn = "db-conn-42"
  puts "open:#{conn}"
  inner_cleanup(conn)
ensure
  puts "close:#{conn}"
end

outer_cleanup
