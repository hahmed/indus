class EqualityWrapper
  def initialize(value)
    @value = value
  end

  def wrap
    EqualityWrapper.new(self)
  end

  def ==(other)
    @value == other
  end
end

object = Object.new
def object.marker
  5
end
wrapper = EqualityWrapper.new(object)
wrapper.wrap
puts wrapper == object
puts wrapper == Object.new
puts wrapper != object
puts wrapper != Object.new
