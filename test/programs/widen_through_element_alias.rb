root = {}
root["a"] = {name: "a"}
a = root["a"]
a["b"] = 1
p root, a
rows = [[1, 2], [3, 4]]
r = rows[0]
r[0] = "s"
p rows
r2 = [0.5] * 2
r2[1] = :sym
p r2
