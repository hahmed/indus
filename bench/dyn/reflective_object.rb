# an object built from a hash of attributes, read back by name (JSON -> model, OpenStruct-like)
class Rec
  def initialize(**attrs)
    attrs.each { |k, v| instance_variable_set(:"@#{k}", v) }
  end
  def get(k) = instance_variable_get(:"@#{k}")
  def keys = instance_variables
end
total = 0
i = 0
while i < 300_000
  r = Rec.new(a: i, b: 2, c: 3)
  total += r.get(:a) + r.get(:b) + r.get(:c) + r.keys.size
  i += 1
end
puts total
