p Integer("0x1A", 16)
p Integer(" -0B101 ", 2)
p Integer("0o17", 8)
p Integer("0d19", 10)
p Integer("0_7")
p Integer("0_7", 0)
p Integer("1_000", 10)
p Integer("ff", 16)
p Integer("z", 36)
p Integer("0b11", 16)
p Integer("0x1", 36)
p Integer("00", 0)
begin
  p Integer("12junk", 10)
rescue ArgumentError
  puts "trailing junk"
end
begin
  p Integer("0x", 16)
rescue ArgumentError
  puts "empty prefix"
end
begin
  p Integer("1__0", 10)
rescue ArgumentError
  puts "double underscore"
end
begin
  p Integer("10", 1)
rescue ArgumentError
  puts "invalid radix"
end
begin
  p Integer("09", 0)
rescue ArgumentError
  puts "invalid octal"
end
