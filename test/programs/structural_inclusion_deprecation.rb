module CodecHooks
  PREFIX = "codec"
  module ClassMethods
    def description
      PREFIX
    end
    def decode(bytes)
      new(bytes)
    end
  end
  def self.included(base)
    base.extend(ClassMethods)
  end
  def encode
    @bytes
  end
end

class HookEnvelope
  include CodecHooks
  class Legacy; end
  deprecate_constant :Legacy
  def initialize(bytes)
    @bytes = bytes
  end
end

GC.start
puts HookEnvelope.description
puts HookEnvelope.decode("encoded-payload").encode
