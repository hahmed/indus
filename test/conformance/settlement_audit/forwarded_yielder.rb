class First
  def visit
    yield 1
  end

  def run(callback)
    visit(&callback)
  end
end

class Second
  def visit
    yield 2
  end
end

First.new.run(->(n) { puts n })
