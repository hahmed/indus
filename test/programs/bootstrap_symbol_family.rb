class SymbolFamily
  [:First, :Second].each do |name|
    klass = Class.new(self) {
      define_method(:label) { name }
    }
    self.const_set(name, klass)
  end
end
p SymbolFamily::First.new.label
p SymbolFamily::Second.new.label
GC.start
p SymbolFamily::First.new.label
puts SymbolFamily::First.name
