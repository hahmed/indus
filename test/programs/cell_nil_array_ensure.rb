class Item
  attr_reader :name
  def initialize(name) = @name = name
end

class Holder
  def initialize(items) = @items = items
  def first_name = @items[0].name
end

def read_in_ensure
  items = [Item.new("alpha")]
  Holder.new(items).first_name
ensure
  puts "count=#{items ? items.size : 0}"
end

puts read_in_ensure
