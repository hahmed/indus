h = {a: 1, b: 2}
p h.sum([]) { |k, v| [v] }
p h.sum(10) { |k, v| v }
p [1, 2, 3].sum(10) { |v| v * 2 }
p [1, 2].sum([]) { |v| [v] }
p({}.sum([]) { |k, v| [v] })
