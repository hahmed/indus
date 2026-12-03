# Reduced from the Ruby OpenSSL wrapper's load-time subclass generation.
class BaseDigest
end
%w[SHA1 SHA256].each do |name|
  generated = Class.new(BaseDigest)
  BaseDigest.const_set(name, generated)
end
puts BaseDigest::SHA256.superclass.name
