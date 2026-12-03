ROOT_VALUE = 55
module ScopeSpace
  VALUE = 11
  class Parent
    VALUE = 22
    class Token
    end
  end
  class Child < Parent
    def value
      VALUE
    end
    def self.token_name
      Token.name
    end
  end
  module Nested
    VALUE = 33
    class Token
    end
  end
end
module OtherScope
  VALUE = 44
  class ScopeSpace::Nested::Token
    def value
      VALUE
    end
    def root_value
      ::ROOT_VALUE
    end
  end
end
puts ScopeSpace::Child.new.value
puts ScopeSpace::Child.token_name
puts ScopeSpace::Nested::Token.new.value
puts ScopeSpace::Nested::Token.new.root_value
puts ScopeSpace::Parent::Token.name
puts ScopeSpace::Nested::Token.name
p ScopeSpace.constants.sort
p defined?(ScopeSpace::VALUE)
class HeaderParent
end
module HeaderSpace
  class Child < HeaderParent
  end
  class HeaderParent
  end
end
puts HeaderSpace::Child.superclass.name
puts HeaderSpace::HeaderParent.name
