$word = +"a"
class NilClass
  def word = $word
end
class Integer
  def word = +"number"
end
def value(flag)
  receiver = flag ? 8 : nil
  receiver.word
end
p value(false), value(true)
