p "%.*f" % [2, 3.14159]
p "%*.*f" % [9, 3, 2.5]
p "%.*s" % [3, "abcdef"]
p "%.*f" % [-1, 2.5]
p "%*d" % [-5, 7]
begin
  p "%d" % []
rescue ArgumentError
  puts "missing value"
end
begin
  p "%" % []
rescue ArgumentError
  puts "incomplete conversion"
end
begin
  p "%*d" % []
rescue ArgumentError
  puts "missing width"
end
begin
  p "%.*f" % []
rescue ArgumentError
  puts "missing precision"
end
begin
  p "%2$d" % [1]
rescue ArgumentError
  puts "missing indexed argument"
end
begin
  p "%0$d" % [1]
rescue ArgumentError
  puts "zero index"
end
begin
  p "%q" % [1]
rescue ArgumentError
  puts "unknown conversion"
end
