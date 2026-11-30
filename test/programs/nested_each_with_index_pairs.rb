a = [[0, 101]]
p a.each_with_index.map { |x, i| [i, x] }
b = [101]
p b.each_with_index.map { |x, i| [i, x] }.each_with_index.map { |x, i| [i, x] }
