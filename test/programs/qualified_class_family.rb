module FamilySpace
  class Base
    attr_reader :label
    def initialize(label, data = nil)
      @label = label
    end
  end

  class Digest < Base
    %w[SHA1 SHA256].each do |name|
      klass = Class.new(Digest) {
        define_method(:initialize, ->(data = nil) { super(name, data) })
      }
      singleton = (class << klass; self; end)
      singleton.class_eval {
        define_method(:label_for) { |data| new(data).label }
      }
      const_set(name, klass)
    end

    # This header's Digest is the outer class, not the new child itself.
    class Digest < Digest
    end
  end
end
module OtherFamilySpace
  class Digest
    def label
      "unrelated"
    end
  end
end
puts FamilySpace::Digest.name
puts FamilySpace::Digest::Digest.name
puts FamilySpace::Digest::Digest.superclass.name
puts FamilySpace::Digest::SHA256.name
puts FamilySpace::Digest::SHA256.superclass.name
puts FamilySpace::Digest::SHA256.label_for("input")
puts OtherFamilySpace::Digest.new.label
p FamilySpace::Digest.const_defined?(:SHA1)
p FamilySpace::Digest.constants.sort
GC.start
puts FamilySpace::Digest::SHA1.new.label
