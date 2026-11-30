require_relative "../../lib/indus/rt/big"

[-(10**20), 10**20, 10**40 + 17].each do |a|
  [0, 1, 2, 31, 1000].each do |e|
    [-1009, -1, 1, 1000, 10**20 + 39].each do |m|
      got = __big_to_s(__big_pow_mod(__big_from_int(a), e, __big_from_int(m)))
      want = a.pow(e, m).to_s
      abort "#{a}.pow(#{e}, #{m}): #{got} != #{want}" unless got == want
    end
  end
end

[[1, 0, ZeroDivisionError], [-1, 7, RangeError]].each do |e, m, error|
  begin
    __big_pow_mod(__big_from_int(10**20), e, __big_from_int(m))
    abort "expected #{error}"
  rescue error
  end
end
puts "big modular pow: 75 cases, 2 exceptions passed"
