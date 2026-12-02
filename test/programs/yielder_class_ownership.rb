class FirstYielder
  def run
    yield 1
  end
  alias execute run
end
class SecondYielder
  def run
    yield 2
  end
  alias execute run
end
p FirstYielder.new.run { |value| value + 10 }
p SecondYielder.new.run { |value| value + 10 }
p FirstYielder.new.execute { |value| value + 20 }
p SecondYielder.new.execute { |value| value + 20 }
