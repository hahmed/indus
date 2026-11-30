p [[1, 2], [3, 4]].each_with_index.map { |(a, b), i| a + b + i }
p [1, 2, 3].each_with_index.map { |v, i| v + i }
a = [[1, 2], [3, 4]]
p a.each_with_index.map { |v, i| v[0] + i }
p a
