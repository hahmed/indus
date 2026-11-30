a = [1, 2, 3]
p a.collect! { |x| x * 2 }
p a
p [1, 2, 3].collect! { |x| x }
h = {a: 1, b: 2, c: 3}
p h.sort { |a, b| b[1] <=> a[1] }
p h
