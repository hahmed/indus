# per-object methods (def obj.m / extend) mixed with plain objects in one hot loop (decorated instances, test doubles)
class Node
  attr_reader :v
  def initialize(v) = @v = v
  def weight = @v
end
nodes = (0...100).map { |i| Node.new(i) }
special = nodes[7]
def special.weight = @v * 10
nodes[13].extend(Module.new { def weight = @v + 1000 })
sum = 0
i = 0
while i < 20_000
  nodes.each { |n| sum += n.weight }
  i += 1
end
puts sum
