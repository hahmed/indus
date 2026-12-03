class DigestFamily
  def initialize(algorithm, data = nil)
    @algorithm = algorithm
    @data = data
  end

  def digest(data)
    @algorithm + ":" + data
  end

  %w[SHA1 SHA256].each do |name|
    klass = Class.new(self) {
      define_method(:initialize, ->(data = nil) { super(name, data) })
    }
    singleton = (class << klass; self; end)
    singleton.class_eval {
      define_method(:digest) { |data| new.digest(data) }
    }
    const_set(name.tr('-', '_'), klass)
  end
end
puts DigestFamily::SHA256.digest("abc")
puts DigestFamily::SHA1.digest("other")
puts DigestFamily::SHA256.name
p DigestFamily::SHA256.superclass == DigestFamily
GC.start
puts DigestFamily::SHA256.digest("after-gc")
