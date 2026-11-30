class PredicateValue
  def initialize(v)
    @v = v
  end
  def negate = !@v
  def any = @v.any?
  def none = @v.none?
end
p PredicateValue.new(false).negate
p PredicateValue.new(nil).negate
p PredicateValue.new(true).negate
p PredicateValue.new(0).negate
p PredicateValue.new([false, nil, false]).any
p PredicateValue.new([false, nil, false]).none
