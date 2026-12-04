def record_initialization(label)
  puts label
  label
end

puts "before declarations"
TOP_INITIALIZER = record_initialization("top constant")

module InitializerOrder
  FIRST = record_initialization("module constant")

  class Owner
    FIRST = record_initialization("class constant")

    def initialize
      puts "owner constructor"
      @value = 7
    end

    def value
      @value
    end
  end

  DEFAULT = Owner.new

  module Nested
    VALUE = record_initialization("nested module constant")
  end

  LAST = record_initialization("last module constant")
end

puts "between declarations"
module InitializerOrder
  REOPENED = record_initialization("reopened module constant")
  class Owner
    REOPENED = record_initialization("reopened class constant")
  end
end

class InitializationParent
  def self.inherited(child)
    puts "inherited hook"
  end
end
puts "before child"
class InitializationChild < InitializationParent
  VALUE = record_initialization("child constant")
end

puts "after declarations"
puts InitializerOrder::DEFAULT.value
puts InitializerOrder::Owner::FIRST
puts InitializerOrder::Nested::VALUE
