require "json"
require "fileutils"
require "digest"
require_relative "digest_adapter"
require_relative "hmac_component"
require_relative "../../../lib/indus"
module OpenSSLBootstrap
  # The caller installs independently prepared components into the SAME registry.
  # Preparation stays outside this application compilation/execution path.
  def self.run(registry: Indus::Native::Registry.new, arguments: ARGV)
    arguments = arguments.dup.freeze
    build_dir = File.expand_path("../../../build/openssl-bootstrap", __dir__)
    FileUtils.mkdir_p(build_dir)
    profile = JSON.parse(File.read(ENV.fetch("INDUS_OPENSSL_PROFILE", File.join(build_dir, "profile.json"))))
    raise "unsupported reference profile version" unless profile["profile_version"] == 2
    raise "unsupported reference profile" unless profile.values_at("ruby", "openssl_gem") == ["4.0.9", "4.0.0"]
    raise "socket target platform mismatch" unless profile.fetch('platform') == RUBY_PLATFORM
    raise "unsupported io-wait initialization profile" unless profile.fetch('io_wait') == {
      'gem' => '0.4.0', 'declarations_unchanged' => true, 'requires' => [true, false, false, false],
    }
    raise "mode must be store, openssl, rails, or program FILE" unless arguments.empty? || %w[store openssl rails program].include?(arguments[0])
    registry.feature('indus_core_boundary.so', path: File.join(__dir__, 'core.rb'))
    registry.feature('io/nonblock.so', path: File.join(__dir__, 'nonblock.rb'))
    registry.feature_alias('io/nonblock', of: 'io/nonblock.so')
    registry.feature('io/wait.so', path: File.join(__dir__, 'wait.rb'))
    registry.feature_alias('io/wait', of: 'io/wait.so')
    registry.imported_class(:"OpenSSL::Buffering::Buffer") unless arguments[0] == 'store'
    registry.reference_instance_methods(:String, names: profile.fetch('string_methods').map(&:to_sym))
    registry.imported_class(:IO)
    registry.reference_instance_methods(:IO,
      names: profile.fetch('io_methods').map(&:to_sym),
      own: profile.fetch('io_own_methods').map(&:to_sym))
    crypto = Indus::Native::Library.new(ENV.fetch("INDUS_LIBCRYPTO"))
    ssl = Indus::Native::Library.new(ENV.fetch("INDUS_LIBSSL"))
    {
      store: [crypto, "X509_STORE_new", [], :pointer],
      free_store: [crypto, "X509_STORE_free", [:pointer], :void],
      paths: [crypto, "X509_STORE_set_default_paths", [:pointer], :int32],
      flags: [crypto, "X509_STORE_set_flags", [:pointer, :size_t], :int32],
      callback: [crypto, "X509_STORE_set_verify_cb", [:pointer, :pointer], :void],
      init_ssl: [ssl, "OPENSSL_init_ssl", [:size_t, :pointer], :int32],
      version_num: [crypto, "OpenSSL_version_num", [], :size_t],
    }.each { |key, (lib, sym, args, result)| registry.bind(key, library: lib, symbol: sym, arguments: args, result: result) }
    registry.root(:default_store, allocate: :store, release: :free_store)
    arena_library = nil
    arena_classes = []
    if (arena_path = ENV['INDUS_DIGEST_ARENA'])
      manifest = JSON.parse(File.read(arena_path + '.json'))
      raise 'Digest arena artifact mismatch' unless manifest.fetch('binary_sha256') == Digest::SHA256.file(arena_path).hexdigest
      raise 'Digest arena source mismatch' unless manifest.fetch('source_sha256') == Digest::SHA256.file(File.join(__dir__, 'digest_arena.c')).hexdigest
      arena_library = Indus::Native::Library.new(arena_path)
      {
        digest_arena_new: ['indus_digest_arena_new', [], :pointer],
        digest_arena_free: ['indus_digest_arena_free', [:pointer], :void],
        digest_record_new: ['indus_digest_record_new', [:pointer], :pointer],
        digest_headers: ['indus_digest_headers', [], :size_t],
        digest_provider: ['indus_digest_provider', [], :size_t],
        digest_initialize: ['indus_digest_initialize', [:pointer, :pointer], :int32],
        digest_update: ['indus_digest_update', [:pointer, :pointer, :size_t], :int32],
        digest_reset: ['indus_digest_reset', [:pointer], :int32],
        digest_size: ['indus_digest_size', [:pointer], :int32],
        digest_block_size: ['indus_digest_block_size', [:pointer], :int32],
        digest_name: ['indus_digest_name', [:pointer], :pointer],
        digest_finish: ['indus_digest_finish', [:pointer], :pointer],
        digest_clear: ['indus_digest_clear', [:pointer], :void],
        digest_reason: ['indus_digest_reason', [:pointer], :pointer],
        digest_error_count: ['indus_digest_error_count', [:pointer], :int32],
        digest_error_at: ['indus_digest_error_at', [:pointer, :int32], :pointer],
      }.each { |key, (symbol, arguments, result)| registry.bind(key, library: arena_library, symbol: symbol, arguments: arguments, result: result) }
      libc = Indus::Native::Library.new('/usr/lib/libSystem.B.dylib')
      registry.bind(:digest_malloc, library: libc, symbol: 'malloc', arguments: [:size_t], result: :pointer)
      registry.bind(:digest_free, library: libc, symbol: 'free', arguments: [:pointer], result: :void)
      registry.root(:digest_arena, allocate: :digest_arena_new, release: :digest_arena_free)
      registry.words(:'OpenSSL::Digest', :digest_state)
      arena_classes = profile.fetch('openssl_entries').select { _1['kind'] == 'class' && (_1['name'] == 'OpenSSL::Digest' || _1['ancestors'].include?('OpenSSL::Digest')) }.map { _1['name'] }
      arena_classes.each { registry.arena_class(_1.to_sym, root: :digest_arena, allocate: :digest_record_new, word: :digest_state) }
    end
    hmac_component = nil
    if (prepared = ENV['INDUS_HMAC_COMPONENT'])
      hmac_component = OpenSSLHMACComponent.install(registry, prepared, profile, crypto.path, ssl.path)
      arena_classes << 'OpenSSL::HMAC'
    end
    registry.words(:"OpenSSL::X509::Store", :address)
    registry.passthrough(:verify, arguments: [:int32, :pointer], result: :int32)
    store = <<~'RUBY'
      private
      def __native_allocate_store
        address = __native_root_allocate(:default_store)
        raise "X509_STORE_new failed" if address == 0
        __native_word_set(:address, address)
      end
      def initialize
        __native_call(:callback, __native_word_get(:address), __native_callback(:verify))
        @verify_callback = nil
        @error = nil
        @error_string = nil
        @chain = nil
      end
      public
      attr_reader :verify_callback, :error, :error_string, :chain
      def set_default_paths
        raise OpenSSL::X509::StoreError, "X509_STORE_set_default_paths" unless __native_call(:paths, __native_word_get(:address)) == 1
        nil
      end
      def flags=(value)
        __native_call(:flags, __native_word_get(:address), value)
        value
      end
    RUBY
    literal = nil
    literal = lambda do |v|
      case v[0]
      when "integer" then v[1]
      when "float", "boolean" then v[1].inspect
      when "string" then v[1].dump + (v[2] ? ".freeze" : "")
      when "symbol" then v[1].to_sym.inspect
      when "nil" then "nil"
      when "array" then "[#{v[1].map { literal.call(_1) }.join(',')}]"
      when "hash" then "{#{v[1].map { |k, x| "#{literal.call(k)}=>#{literal.call(x)}" }.join(',')}}"
      else raise "unsupported constant #{v.inspect}"
      end
    end
    make = lambda do |entries, prefix|
      source = +prefix
      known = ['', *%w[Object IO StandardError Exception]]
      known += profile.fetch('digest').map { _1['name'] } unless prefix.empty?
      pending = entries.reject { _1['name'].start_with?('OpenSSL::Marshal') }
      until pending.empty?
        entry = pending.find do |candidate|
          known.include?(candidate['name'].rpartition('::').first) &&
            (candidate['kind'] == 'module' || known.include?(candidate['superclass']))
        end or raise "unresolved namespace parents #{pending.map { _1['name'] }}"
        pending.delete(entry)
        name = entry['name']
        if entry['kind'] == 'class'
          source << "class #{name} < #{entry['superclass']}; end\n"
          unless entry['ancestors'].include?('Exception') && name != 'SystemCallError' && !name.start_with?('Errno::')
            registry.imported_class(name.to_sym, allocator: name == 'OpenSSL::X509::Store' ? :__native_allocate_store : nil) unless arena_classes.include?(name)
          end
        else
          source << "module #{name}; end\n"
        end
        known << name
      end
      entries.each do |entry|
        name = entry['name']
        next if name.start_with?('OpenSSL::Marshal')
        source << "#{entry['kind']} #{name}\n"
        if entry['kind'] == 'class'
          entry['ancestors'].take_while { _1 != entry['superclass'] }.reverse_each do |mixin|
            source << "include #{mixin}\n" unless %w[Kernel BasicObject].include?(mixin)
          end
        end
        entry['constants'].each do |key, value|
          if value[0] == 'namespace'
            source << "#{key}=#{value[1]}\n" unless value[1] == "#{name}::#{key}"
          else
            source << "#{key}=#{literal.call(value)}\n"
          end
        end
        %w[singleton public private protected].each do |visibility|
          source << "#{visibility}\n" unless visibility == 'singleton'
          entry[visibility].each do |method, description|
            next unless description['native']
            next if name == 'OpenSSL::X509::Store' && %w[initialize set_default_paths flags= verify_callback error error_string chain].include?(method)
            next if arena_library && name == 'Digest::Instance' && %w[digest hexdigest].include?(method)
            next if arena_library && name == 'OpenSSL::Digest' && %w[initialize update << reset finish digest_length block_length name].include?(method)
            next if hmac_component && name == 'OpenSSL::HMAC' && visibility != 'singleton' && hmac_component.fetch(:names).include?(method)
            arity = description['arity']
            required = arity < 0 ? -arity - 1 : arity
            args = required.times.map { |i| "arg#{i}" }
            args << '*rest' if arity < 0
            receiver = visibility == 'singleton' ? 'self.' : ''
            source << "def #{receiver}#{method}(#{args.join(',')}); __native_unavailable(#{"#{name}#{receiver.empty? ? '#' : '.'}#{method}".dump}); end\n"
          end
        end
        source << store if name == 'OpenSSL::X509::Store'
        source << OpenSSLDigestAdapter::INSTANCE if arena_library && name == 'Digest::Instance'
        source << OpenSSLDigestAdapter::DIGEST if arena_library && name == 'OpenSSL::Digest'
        source << hmac_component.fetch(:body) if hmac_component && name == 'OpenSSL::HMAC'
        source << "private\n" << registry.arena_stage_source(name.to_sym) if arena_classes.include?(name)
        source << "end\n"
      end
      source
    end
    unless arguments[0] == 'store'
      socket_source = make.call(profile.fetch('socket'), '')
      File.write(File.join(build_dir, 'socket_native.rb'), socket_source)
      registry.feature('socket.so', path: File.join(build_dir, 'socket_native.rb'))
    end
    digest_source = make.call(profile.fetch('digest'), '')
    constants = profile.fetch('openssl_entries').find { _1['name'] == 'OpenSSL' }.fetch('constants').to_h
    version = Integer(constants.fetch('OPENSSL_VERSION_NUMBER')[1])
    version_guard = "raise 'OpenSSL library/header mismatch' unless __native_call(:version_num) == #{version}\n"
    if arena_library
      version_guard << "raise 'Digest arena header/provider mismatch' unless __native_call(:digest_headers) == #{version} && __native_call(:digest_provider) == #{version}\n"
      version_guard = OpenSSLDigestAdapter::HELPERS + version_guard
    end
    native_init = "raise 'OPENSSL_init_ssl' unless __native_call(:init_ssl,0,0)==1\n"
    if hmac_component
      native_init << "raise 'HMAC header/provider mismatch' unless __native_call(:hmac_component_headers) == #{version} && __native_call(:hmac_component_provider) == #{version}\n"
      native_init << "__native_root_allocate(:hmac_component)\n"
    end
    openssl_source = make.call(profile.fetch('openssl_entries'), "require 'indus_core_boundary.so'\nRUBY_VERSION = #{profile.fetch('ruby').dump}\nRUBY_PLATFORM = #{profile.fetch('platform').dump}.freeze\nrequire 'thread'\nrequire 'digest'\nmodule OpenSSL; end\nrequire 'openssl/marshal'\nmodule IO::WaitReadable; end\nmodule IO::WaitWritable; end\n#{version_guard}#{native_init}")
    File.write(File.join(build_dir, 'digest_native.rb'), digest_source)
    File.write(File.join(build_dir, 'openssl_native.rb'), openssl_source)
    registry.feature('digest.so', path: File.join(build_dir, 'digest_native.rb'))
    registry.feature(arguments[0] == 'store' ? 'indus_openssl_store.so' : 'openssl.so', path: File.join(build_dir, 'openssl_native.rb'))
    source = if arguments[0] == 'store'
      <<~RUBY
        require 'indus_openssl_store.so'
        store = OpenSSL::X509::Store.new
        raise 'paths return' unless store.set_default_paths.nil?
        raise 'callback' unless store.verify_callback.nil?
        raise 'error' unless store.error.nil?
        raise 'error string' unless store.error_string.nil?
        raise 'chain' unless store.chain.nil?
        names = store.instance_variables
        raise 'reflection' unless names.length == 4
        raise 'missing callback' unless names.include?(:@verify_callback)
        raise 'missing error' unless names.include?(:@error)
        raise 'missing error string' unless names.include?(:@error_string)
        raise 'missing chain' unless names.include?(:@chain)
        i = 0
        while i < 30
          Array.new(100000, i)
          GC.start
          i += 1
        end
        raise 'paths after GC' unless store.set_default_paths.nil?
        puts 'native class allocation and initialization: ok'
      RUBY
    elsif arguments[0] == 'rails'
      "require 'rails'\nputs 'rails loaded'\n"
    elsif arguments[0] == 'program'
      File.read(arguments.fetch(1))
    else
      "require 'openssl'\nputs OpenSSL::OPENSSL_VERSION\n"
    end
    unit = Indus.compile(source, file: arguments[0] == 'program' ? arguments.fetch(1) : nil, native: registry)
    Indus::Metal.run(unit)
  end
end

OpenSSLBootstrap.run if $PROGRAM_NAME == __FILE__
