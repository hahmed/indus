# send with a name chosen at run time over a small set (routers, visitors, state machines)
class Ops
  def add(a, b) = a + b
  def sub(a, b) = a - b
  def mul(a, b) = a * b
end
ops = Ops.new
names = [:add, :sub, :mul]
acc = 0
i = 0
while i < 3_000_000
  acc = ops.send(names[i % 3], acc, i) % 1_000_003
  i += 1
end
puts acc
