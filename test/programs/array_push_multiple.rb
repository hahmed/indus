p [1, 2, 3].push(4, 5)
a = [1]
p a.push(2, 3, 4)
p a
p a.push
n = 0
p a.push(n += 1, n += 1)
p n
class Bag
  def initialize
    @items = [1]
  end
  def add
    @items.push(2, 3)
  end
  def items = @items
end
b = Bag.new
p b.add
p b.items
