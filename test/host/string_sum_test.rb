require_relative "../../lib/indus/rt/core"
def __ld8(s, i) = s.getbyte(i)
count = 0
["", "abc", "héllo", "z" * 1000, "\x00\xff".b].each do |s|
  [-1, 0, 1, 8, 16, 62, 63, 1000].each do |bits|
    got = __str_sum1(s, bits)
    want = s.sum(bits)
    abort "#{s.inspect}.sum(#{bits}): #{got} != #{want}" unless got == want
    count += 1
  end
end
puts "string sum: #{count} cases passed"
