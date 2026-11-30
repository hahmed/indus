def g(x)
  x || return
  x * 2
end
p g(3), g(nil)
z = case 3 when 1 then :a end
p z
w = if false then 1 end
p w
def gg(&b) = b.call
p gg { 1 }, gg { nil }
class Node
  attr_reader :ctx
  def initialize(ctx) = @ctx = ctx
  def describe = "#{@ctx.inspect}"
end
puts Node.new(nil).describe
def f(s) = s.scan(/\d/) { print _1 }
p f("a1b2")
