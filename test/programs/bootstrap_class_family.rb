class FamilyBase
  attr_reader :algorithm, :input
  def initialize(algorithm, input = nil)
    @algorithm = algorithm
    @input = input
  end
end
%w[SHA1 SHA256].each do |name|
  generated = Class.new(FamilyBase) do
    define_method(:initialize, ->(data = nil) { super(name, data) })
    define_method(:family) { name }
    define_method(:shadow) { |name| name }
    define_method(:rest_shadow) { |*name| name[0] }
    define_method(:later) { -> { name } }
    define_method(:nested_shadow) { ["inner"].map { |name| name }.first }
  end
  FamilyBase.const_set(name, generated)
end
puts FamilyBase::SHA256.superclass.name
puts FamilyBase::SHA256.name
object = FamilyBase::SHA256.new("abc")
puts object.algorithm
puts object.input
puts object.family
p object.family.equal?(object.family)
GC.start
puts object.family
p FamilyBase.const_defined?(:SHA256)
puts FamilyBase.const_get(:SHA1).name
p FamilyBase.constants.sort
p FamilyBase::SHA1.new.input
puts object.shadow("argument")
puts object.rest_shadow("rest")
object.family.setbyte(0, 88)
GC.start
puts object.family
puts object.algorithm
puts FamilyBase::SHA256.name
p object.is_a?(FamilyBase)
callback = object.later
GC.start
puts callback.call
puts object.nested_shadow
