class CipherFamily
  attr_reader :algorithm
  def initialize(algorithm)
    @algorithm = algorithm
  end

  %w[AES DES].each do |name|
    klass = Class.new(CipherFamily) {
      define_method(:initialize) { |*args|
        cipher_name = args.inject(name) { |n, arg| "#{n}-#{arg}" }
        super(cipher_name.downcase)
      }
    }
    const_set(name, klass)
  end
end
puts CipherFamily::AES.new("128", "CBC").algorithm
puts CipherFamily::DES.new("EDE3").algorithm
GC.start
puts CipherFamily::AES.new("256", "GCM").algorithm
puts CipherFamily::AES.name
