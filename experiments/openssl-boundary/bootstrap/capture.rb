# Reference metadata only; capture before JSON alters Object's ancestry.
raise "reference Ruby 4.0.9 required" unless RUBY_VERSION == "4.0.9"
gem "openssl", "= 4.0.0"
require "digest.so"
encode = nil
encode = lambda do |value|
  case value
  when String then ["string", value, value.frozen?]
  when Symbol then ["symbol", value.to_s]
  when Integer then ["integer", value.to_s]
  when Float then ["float", value]
  when NilClass then ["nil"]
  when TrueClass, FalseClass then ["boolean", value]
  when Array then ["array", value.map { encode.call(_1) }, value.frozen?]
  when Hash then ["hash", value.map { |k, v| [encode.call(k), encode.call(v)] }, value.frozen?]
  else ["unsupported", value.class.name]
  end
end
capture = lambda do |root|
  visited = {}
  entries = []
  visit = nil
  visit = lambda do |owner|
    next if visited[owner.object_id]
    visited[owner.object_id] = true
    constants = owner.constants(false).sort.filter_map do |key|
      next if owner.autoload?(key)
      value = owner.const_get(key, false)
      if value.is_a?(Module)
        visit.call(value) if value.name && (value.name == root.name || value.name.start_with?(root.name + '::'))
        [key, ["namespace", value.name]]
      else
        [key, encode.call(value)]
      end
    end
    methods = lambda do |names, singleton|
      names.sort.to_h do |key|
        method = singleton ? owner.method(key) : owner.instance_method(key)
        [key, {arity: method.arity, native: method.source_location.nil?}]
      end
    end
    entries << {
      name: owner.name, kind: owner.is_a?(Class) ? "class" : "module",
      superclass: owner.is_a?(Class) ? owner.superclass&.name : nil,
      ancestors: owner.ancestors.drop(1).map(&:name), constants: constants,
      singleton: methods.call(owner.singleton_methods(false), true),
      public: methods.call(owner.public_instance_methods(false), false),
      private: methods.call(owner.private_instance_methods(false), false),
      protected: methods.call(owner.protected_instance_methods(false), false),
    }
  end
  visit.call(root)
  entries
end
digest = capture.call(Digest)
require "openssl.so"
openssl = capture.call(OpenSSL)
require "socket.so"
socket = %w[SystemCallError Errno BasicSocket Socket IPSocket TCPSocket TCPServer UDPSocket UNIXSocket UNIXServer Addrinfo SocketError].flat_map do |name|
  capture.call(Object.const_get(name))
end.uniq { _1[:name] }
# io-wait 0.4.0 is a compatibility feature with an empty Init_wait. Check
# declaration invariance and require aliases on the installed reference only;
# do not execute any descriptor operation or import core IO capabilities.
io_declarations = lambda do
  methods = %i[public private protected].map do |visibility|
    IO.public_send("#{visibility}_instance_methods", false).sort.map do |name|
      method = IO.instance_method(name)
      [visibility, name, method.arity, method.source_location]
    end
  end
  [IO.constants(false).sort.map { [_1, IO.const_get(_1)] }, IO.singleton_methods(false).sort, methods]
end
before_wait = io_declarations.call
wait_requires = %w[io/wait io/wait.so io/wait.bundle io/wait].map { require(_1) }
wait_version = Gem.loaded_specs.fetch('io-wait').version.to_s
raise 'unsupported io-wait reference' unless wait_version == '0.4.0'
raise 'io-wait declaration effects changed' unless before_wait == io_declarations.call
raise 'io-wait require identity changed' unless wait_requires == [true, false, false, false]
profile = {
  profile_version: 2,
  ruby: RUBY_VERSION, platform: RUBY_PLATFORM,
  openssl_gem: Gem.loaded_specs.fetch('openssl').version.to_s,
  openssl: OpenSSL::OPENSSL_VERSION, digest: digest, openssl_entries: openssl,
  socket: socket,
  string_methods: String.public_instance_methods | String.protected_instance_methods,
  io_methods: IO.public_instance_methods | IO.protected_instance_methods,
  io_own_methods: IO.public_instance_methods(false) | IO.protected_instance_methods(false),
  io_wait: { gem: wait_version, declarations_unchanged: true, requires: wait_requires },
}
require "json"
puts JSON.pretty_generate(profile)
