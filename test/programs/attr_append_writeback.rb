class Cell
  attr_accessor :links
  def initialize = @links = []
end
a = Cell.new
a.links << 1
a.links << 2
p a.links
cells = (0...2).map { |i| Cell.new }
cells.each { |c| c.links << 1 }
p cells.map { |c| c.links }
cells.each { |c| cells.each { |d| c.links << d } }
p cells.map { |c| c.links.size }
