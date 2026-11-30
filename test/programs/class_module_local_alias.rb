module AliasFunctions
  module_function
  def answer(x = 40)
    x + 2
  end
end
class AliasConstructor
  def value
    7
  end
  def self.answer
    9
  end
end
functions = AliasFunctions
puts functions.answer
puts functions.answer(3)
klass = AliasConstructor
puts klass.answer
puts klass.new.value
functions = "text"
puts functions.upcase
