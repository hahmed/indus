class First
  def visit
    block_given? ? yield(1) : 10
  end

  alias_method :walk, :visit

  def run(callback)
    visit(&callback)
    walk(&callback)
  end

  def without_block
    visit
  end
end

class Child < First
end

class Second
  def visit
    block_given? ? yield(2) : 20
  end
end

callback = ->(n) { puts n }
First.new.run(callback)
Child.new.run(callback)
First.new.visit(&callback)
Child.new.visit(&callback)
puts First.new.visit
puts Child.new.visit
puts First.new.without_block
puts Child.new.without_block

class Ordinary < First
  def visit
    30
  end
end

puts Ordinary.new.visit
