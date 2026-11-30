begin
  p(-123.digits)
rescue Math::DomainError => e
  puts e.message
end
begin
  p(-123.digits(16))
rescue Math::DomainError
  puts "negative small"
end
begin
  p((-10**20).digits)
rescue Math::DomainError
  puts "negative big"
end
begin
  p((-10**20).digits(1))
rescue Math::DomainError
  puts "domain before radix"
end
begin
  p(-1.digits(0))
rescue StandardError
  puts "standard error"
end
