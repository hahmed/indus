module ReopeningInventory
  module Instance
    def first(data)
      "first:" + data
    end
  end
  class Parent
    include Instance
  end
end

module ReopeningInventory
  module Instance
    def last(data)
      "last:" + data
    end
  end
end

class ReopeningChild < ReopeningInventory::Parent
end
puts ReopeningChild.new.first("abc")
puts ReopeningChild.new.last("abc")

module ReopeningEarly
  def early
    "early"
  end
  def order
    "early-order"
  end
end
module ReopeningLate
  def late
    "late"
  end
  def order
    "late-order"
  end
end
module ReopeningCombined
  include ReopeningEarly
end
class ReopeningIncluded
  include ReopeningCombined
end
module ReopeningCombined
  include ReopeningLate
end
puts ReopeningIncluded.new.early
puts ReopeningIncluded.new.late
puts ReopeningIncluded.new.order

class ReopeningBase
  def label
    "base"
  end
end
module ReopeningLabel
  def label
    "old"
  end
end
module ReopeningLabel
  def label
    "new:" + super
  end
end
class ReopeningReplacement < ReopeningBase
  include ReopeningLabel
end
puts ReopeningReplacement.new.label

module ReopeningQualified
  module Inner
    def one
      1
    end
  end
end
module ReopeningQualified::Inner
  def two
    2
  end
end
class ReopeningQualifiedView
  include ReopeningQualified::Inner
end
puts ReopeningQualifiedView.new.one
puts ReopeningQualifiedView.new.two
