require_relative "../../lib/indus/rt/enum"
require_relative "../../lib/indus/rt/big"

count = 0
[0, 1, 12345, 10**20, 10**40 + 17].each do |n|
  [2, 3, 10, 16, 1000, 2**40].each do |base|
    want = n.digits(base)
    got = __big_digits(__big_from_int(n), base)
    abort "big digits #{n}, #{base}: #{got} != #{want}" unless got == want
    if n < 2**62
      got = __num_digits1(n, base)
      abort "small digits #{n}, #{base}: #{got} != #{want}" unless got == want
    end
    count += 1
  end
end
[-2, 0, 1].each do |base|
  [0, 12345, 10**20].each do |n|
    begin
      __big_digits(__big_from_int(n), base)
      abort "big digits accepted radix #{base}"
    rescue ArgumentError
    end
    begin
      __num_digits1(n, base)
      abort "small digits accepted radix #{base}"
    rescue ArgumentError
    end
  end
end
[-1, -12345, -(10**20)].each do |n|
  [-2, 0, 1, 2, 10].each do |base|
    begin
      __big_digits(__big_from_int(n), base)
      abort "negative Bignum accepted"
    rescue Math::DomainError
    end
    begin
      __num_digits1(n, base)
      abort "negative Integer accepted"
    rescue Math::DomainError
    end
  end
end
puts "digits: #{count} cases and 48 exceptions passed"
