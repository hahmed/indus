a = [1, 2, 3]
p a.uniq!
p a
b = [1, 1, 2]
p b.uniq!
p b
c = [1, 2, 3]
p c.compact!
p c
d = [1, nil, 2, nil]
p d.compact!
p d
p [].uniq!
p [].compact!
e = ["a", "a", "b"]
p e.uniq!
p e
