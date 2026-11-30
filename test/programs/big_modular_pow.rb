p 3.pow(10, 7)
p 10.pow(2, 7)
a = 10**20
p a.pow(2, 1000)
p a.pow(0, 1)
p a.pow(0, -7)
p a.pow(31, 1009)
p (-a).pow(31, 1009)
p a.pow(31, -1009)
p a.pow(7, 10**20 + 39)
p a.pow(1000, 1009)
begin
  p a.pow(2, 0)
rescue ZeroDivisionError
  puts "zero modulus"
end
begin
  p a.pow(-1, 7)
rescue RangeError
  puts "negative exponent"
end
