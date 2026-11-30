require_relative "../../lib/indus/rt/core"

strings = ["", "0", "00", "0_7", "0x1A", "-0X1a", "0b101", "0o17", "0d19", " +42 ",
           "1_000", "1__0", "_1", "1_", "0x", "0x_1", "0x1z", "09", "10junk", "z", "1\0"]
count = 0
strings.each do |s|
  [0, 2, 8, 10, 16, 36, 1, -2, 37].each do |base|
    want = begin Integer(s, base) rescue ArgumentError; :invalid end
    got = begin __kernel_integer_base(s, base) rescue ArgumentError; :invalid end
    abort "#{s.inspect}, #{base}: #{got.inspect} != #{want.inspect}" unless got == want
    count += 1
  end
end
puts "integer parsing: #{count} cases passed"
