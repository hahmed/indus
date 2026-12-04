module InterpolatedFamily
  class Base
    def initialize(label, mode = "CBC")
      @label = label
      @mode = mode
    end
    attr_reader :label, :mode

    %w[128 192 256].each do |keylen|
      klass = Class.new(Base) {
        define_method(:initialize) { |mode = "CBC"| super(keylen, mode) }
      }
      const_set("AES#{keylen}", klass)
    end
  end
end
puts InterpolatedFamily::Base::AES256.name
puts InterpolatedFamily::Base::AES128.superclass.name
puts InterpolatedFamily::Base::AES192.new.label
puts InterpolatedFamily::Base::AES256.new("GCM").mode
GC.start
puts InterpolatedFamily::Base::AES128.new.label
