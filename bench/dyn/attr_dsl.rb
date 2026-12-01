# a class-level DSL: attributes declared by a macro that calls define_method (ActiveModel-style)
class Model
  def self.attribute(name, default)
    define_method(name) { instance_variable_get(:"@#{name}") || default }
    define_method(:"#{name}=") { |v| instance_variable_set(:"@#{name}", v) }
  end
  attribute :price, 0
  attribute :qty, 1
  attribute :tax, 0
  def total = price * qty + tax
end
m = Model.new
sum = 0
i = 0
while i < 2_000_000
  m.price = i
  m.qty = 2
  m.tax = 1
  sum += m.total
  i += 1
end
puts sum
