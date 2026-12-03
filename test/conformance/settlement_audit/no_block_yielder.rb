class First
  def visit
    block_given? ? yield : 1
  end
end

class Second
  def visit
    block_given? ? yield : 2
  end
end

puts First.new.visit
