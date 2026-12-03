class Parent
  def label
    "parent"
  end

  def report
    label
  end
end

class Child < Parent
  def label
    "child"
  end
end

puts Parent.new.report
puts Child.new.report
