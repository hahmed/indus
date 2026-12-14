class Module
  def alias_attribute(new_name, old_name)
    module_eval <<~RUBY, __FILE__, __LINE__ + 1
      def #{new_name}; self.#{old_name}; end
      def #{new_name}?; self.#{old_name}?; end
      def #{new_name}=(v); self.#{old_name} = v; end
    RUBY
  end
end

class Email
  attr_accessor :title
  def title? = !@title.nil? && !@title.empty?

  alias_attribute :subject, :title
end

module Named
  alias_attribute :label, :name
end

class Item
  include Named
  attr_accessor :name
  def name? = !@name.nil?
end

class AfterPrivate
  attr_accessor :a
  def a? = !@a.nil?

  private
    alias_attribute :b, :a
end

class ClassOrderAfter
  attr_accessor :v
  def v? = !@v.nil?
  alias_attribute :x, :v
  def x = :def_after_wins
end

class ClassOrderBefore
  attr_accessor :v
  def v? = !@v.nil?
  def x = :def_before_overridden
  alias_attribute :x, :v
end

module ModOrderAfter
  alias_attribute :x, :v
  def x = :mod_def_after_wins
end

module ModOrderBefore
  def x = :mod_def_before_overridden
  alias_attribute :x, :v
end

class WithModAfter
  include ModOrderAfter
  attr_accessor :v
  def v? = !@v.nil?
end

class WithModBefore
  include ModOrderBefore
  attr_accessor :v
  def v? = !@v.nil?
end

class CustomOwner
  def self.alias_attribute(new_name, _old_name)
    define_method(new_name) { :owner_shadowed }
  end

  alias_attribute :subject, :title
end

e = Email.new
e.subject = "Hello"
i = Item.new
i.label = "Box"
ap = AfterPrivate.new
ap.b = "public_ok"
coa = ClassOrderAfter.new; coa.v = :from_v
cob = ClassOrderBefore.new; cob.v = :from_v
wma = WithModAfter.new; wma.v = :from_v
wmb = WithModBefore.new; wmb.v = :from_v

p [e.title, e.subject, e.subject?]
p [i.name, i.label, i.label?]
p [ap.a, ap.b, ap.b?]
p [coa.x, cob.x, wma.x, wmb.x, CustomOwner.new.subject]
