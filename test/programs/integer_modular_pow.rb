p 2.pow(61, 5843009213693951)
p 2.pow(62, 5843009213693952)
p 2.pow(63, 5843009213693953)
p 2.pow(64, 5843009213693954)
p 2.pow(5, 7).eql?(4)
p 2.pow(5, 7).eql?(4.0)
p 2.pow(0, 1)
p 2.pow(0, -1)
p 2.pow(0, -7)
p 2.pow(5, -7)
p (-2).pow(5, 7)
p 4000000000.pow(2, 1000000007)
p 4000000000.pow(100, 1000000007)
p 3.pow(100, 10**20 + 39)
p 0.pow(0, 7)
p 0.pow(10, 7)
begin
  p 3.pow(-1, 7)
rescue RangeError
  puts "negative exponent"
end
begin
  p 3.pow(0, 0)
rescue ZeroDivisionError
  puts "zero modulus"
end
