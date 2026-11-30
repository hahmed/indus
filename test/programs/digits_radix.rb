p 0.digits(2)
p 12345.digits(16)
p (10**20).digits(2)
p (10**20).digits(1000)
p (10**20).digits(2**40)
p ((10**20) % 1).digits(10)
begin
  p 12345.digits(1)
rescue ArgumentError
  puts "small radix one"
end
begin
  p 12345.digits(-2)
rescue ArgumentError
  puts "small negative radix"
end
begin
  p 0.digits(0)
rescue ArgumentError
  puts "zero checks radix"
end
begin
  p (10**20).digits(1)
rescue ArgumentError
  puts "big radix one"
end
begin
  p (10**20).digits(0)
rescue ArgumentError
  puts "big radix zero"
end
begin
  p (10**20).digits(-2)
rescue ArgumentError
  puts "big negative radix"
end
