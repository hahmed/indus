class Module
  def readonly_prop(name)
    attr_reader name
  end

  def readonly_props(*names)
    names.each { |n| readonly_prop(n) }
  end

  def shared_field(name)
    attr_reader name
  end

  def uncalled_runtime_helper
    raise "must not run at compile time"
  end
end

class Class
  def prop(name, default: nil)
    define_method(name) { instance_variable_defined?("@#{name}") ? instance_variable_get("@#{name}") : default }
    define_method("#{name}=") { |v| instance_variable_set("@#{name}", v) }
  end

  def shared_field(name)
    attr_accessor name
  end
end

class Class
  def props(*names)
    names.each { |n| prop(n) }
  end
end

module Tagged
  readonly_props :tag, :kind
  shared_field :label
end

class User
  include Tagged
  prop :role, default: :member
  props :first, :last
  shared_field :score

  def initialize(tag, kind, label)
    @tag = tag
    @kind = kind
    @label = label
  end
end

class Shadowed
  def self.shared_field(name)
    define_method(name) { :from_own_macro }
  end

  shared_field :custom
end

module OrderAfter
  readonly_prop :x
  def x = :after_wins
end

module OrderBefore
  def x = :before_overridden
  readonly_prop :x
end

class WithOrderAfter
  include OrderAfter
  def initialize(x) = @x = x
end

class WithOrderBefore
  include OrderBefore
  def initialize(x) = @x = x
end

module Outer
  class Class
    def value = :nested_class
  end
end

u = User.new("t1", "k1", "L1")
u.score = 99
u.first = "Ada"
u.last = "Lovelace"
p [u.tag, u.kind, u.label, u.role, u.score, u.first, u.last]
u.role = :admin
p [u.role, Shadowed.new.custom, Outer::Class.new.value, WithOrderAfter.new(:ivar).x, WithOrderBefore.new(:ivar).x]
