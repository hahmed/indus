tokens = %w[P 3 4]
tokens[1..-1] = tokens[1..-1].map(&:to_i)
p tokens
a = [1, 2, 3, 4]
a[1, 2] = [9]
p a
c = [1, 2]
c[0, 1] = 5
p c
w = [1, "s"]
p w[1] * 2
