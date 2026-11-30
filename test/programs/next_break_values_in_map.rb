def nexts(n) = (0...n).map { |i| next 7 if i.odd?; i * 10 }
p nexts(4)
p [1, 2, 3].map { |x| next 0 if x == 2; x }, [1, 2, 3].inject(0) { |s, x| next s if x == 2; s + x }
def breaks(n) = (0...n).map { |i| break [] if i > 5; i }
p breaks(3), breaks(9)
q = [1, 2, 3].map { |x| break 99 if x == 2; x }
p q
r = [1, 2, 3].each { |x| break x * 10 if x == 2 }
p r
