require_relative "native_component_adapter"

# Admission/instance bodies only. Public singleton wrappers still come from installed hmac.rb.
module OpenSSLHMACComponent
  SOURCE_PIN = "7e041dd1a3a82fec662b05269df61ad3d8bb8cd7509ee67b48e3bbf53a2f52dc"
  WRAPPER_PIN = "c83bf325f9dc446ea0d24daa6bd43ed5150a928b4527c7d112d5173a9b88209c"
  COMPONENT_PIN = "c73124e1e51158c3459a5aa47a3dd856b31bf4d17ccc4dc2d7dede8667c9b9f0"
  ABI_PIN = "adc0489ac65c1724a74fdb4e1b2fcdf0b42a2975a839cf82aa4be2b47afa7581"
  PROVIDER_ADAPTER_PIN = "5648779797f556e9b3acf6087dcb22393d3d85e64dfc7e3a2855f1c91d7890b0"

  def self.install(registry, prepared, profile, crypto_path, ssl_path)
    manifest = JSON.parse(File.read(File.join(prepared, "component.json")))
    raise "HMAC component role mismatch" unless manifest.fetch("role") == "original_full_ossl_hmac_C_and_Init_NATIVE_COMPONENT_ONLY"
    raise "HMAC source/wrapper pin mismatch" unless manifest.fetch("pins").values_at("ossl_hmac.c", "lib/openssl/hmac.rb") == [SOURCE_PIN, WRAPPER_PIN]
    %w[inputs artifacts].each do |kind|
      manifest.fetch(kind).each do |path, sha|
        raise "HMAC sealed #{kind} mismatch: #{path}" unless Digest::SHA256.file(path).hexdigest == sha
      end
    end
    inputs = manifest.fetch("inputs")
    { "component.c" => COMPONENT_PIN, "component_abi.h" => ABI_PIN, "provider.rb" => PROVIDER_ADAPTER_PIN }.each do |name, pin|
      raise "HMAC component ABI source mismatch" unless inputs.any? { |path, sha| File.basename(path) == name && sha == pin }
    end
    library_path = File.realpath(File.join(prepared, "hmac-component.dylib"))
    raise "HMAC selected artifact mismatch" unless library_path == File.realpath(manifest.fetch("library"))
    provider = JSON.parse(File.read(File.join(prepared, "provider.json")))
    raise "HMAC embedded provider mismatch" unless provider == manifest.fetch("provider")
    raise "HMAC bootstrap provider mismatch" unless [crypto_path, ssl_path].all? { Digest::SHA256.file(_1).hexdigest == provider.fetch("library_sha256") }
    wrapper = $LOAD_PATH.filter_map { |path| file = File.join(path, "openssl/hmac.rb"); file if File.file?(file) }.first
    # INDUS_LOAD_PATH is a compiler input rather than the producer's Ruby $LOAD_PATH.
    wrapper ||= ENV.fetch("INDUS_LOAD_PATH").split(File::PATH_SEPARATOR).map { File.join(_1, "openssl/hmac.rb") }.find { File.file?(_1) }
    raise "HMAC consumed wrapper mismatch" unless wrapper && Digest::SHA256.file(wrapper).hexdigest == WRAPPER_PIN
    provider_adapter = inputs.keys.find { File.basename(_1) == "provider.rb" }
    require provider_adapter
    handles = HMACProvider.admit_runtime(provider, library_path)
    library = Indus::Native::Library.new(library_path)
    bindings = {
      open: ["hc_open", [], :pointer], close: ["hc_close", [:pointer], :void],
      allocate: ["hc_arena_alloc", [:pointer], :pointer],
      mark: ["hc_gc_mark", [:pointer, :pointer, :size_t], :void],
      sweep: ["hc_gc_sweep", [:pointer, :size_t], :void],
      pressure: ["hc_needs_gc", [:pointer], :size_t],
      clear_scratch: ["hc_clear_scratch", [:pointer], :void],
      invoke: ["hc_arena_invoke", [:pointer, :size_t, :pointer, :pointer, :size_t, :pointer, :size_t, :pointer], :pointer],
      status: ["hc_status", [:pointer], :size_t], error: ["hc_error", [:pointer], :pointer],
      error_class: ["hc_error_class", [:pointer], :pointer], error_has_errors: ["hc_error_has_errors", [:pointer], :size_t],
      error_count: ["hc_error_count", [:pointer], :size_t], error_item: ["hc_error_item", [:pointer, :size_t], :pointer],
      length: ["hc_length", [:pointer, :pointer], :size_t], byte: ["hc_byte", [:pointer, :pointer, :size_t], :size_t],
      headers: ["hc_header_number", [], :size_t], provider: ["hc_provider_number", [], :size_t],
    }
    api = bindings.to_h do |key, (symbol, arguments, result)|
      native_key = :"hmac_component_#{key}"
      registry.bind(native_key, library: library, symbol: symbol, arguments: arguments, result: result)
      [key, native_key]
    end
    libc = Indus::Native::Library.new("/usr/lib/libSystem.B.dylib")
    { malloc: ["malloc", [:size_t], :pointer], free: ["free", [:pointer], :void] }.each do |key, (symbol, arguments, result)|
      api[key] = :"hmac_component_#{key}"
      registry.bind(api[key], library: libc, symbol: symbol, arguments: arguments, result: result)
    end
    registry.root(:hmac_component, allocate: api.fetch(:open), release: api.fetch(:close))
    registry.words(:"OpenSSL::HMAC", :hmac_state)
    registry.arena_class(:"OpenSSL::HMAC", root: :hmac_component, allocate: api.fetch(:allocate), word: :hmac_state,
      check: :__native_component_check, mark: api.fetch(:mark), sweep: api.fetch(:sweep), pressure: api.fetch(:pressure))
    inventory = JSON.parse(File.read(File.join(prepared, "init-inventory.json"))).fetch("methods")
    entry = profile.fetch("openssl_entries").find { _1.fetch("name") == "OpenSSL::HMAC" }
    methods = inventory.map do |record|
      name = record.fetch("name")
      visibility = %w[public private protected].find { entry.fetch(_1).key?(name) }
      description = visibility && entry.fetch(visibility).fetch(name)
      raise "HMAC Init/VM method inventory mismatch" unless record.fetch("owner") == "OpenSSL::HMAC" && description && description.fetch("native") && description.fetch("arity") == record.fetch("arity")
      # Explicit native parameter/result schema; no match on application call spellings.
      result = name == "initialize_copy" ? :copy : %w[digest hexdigest inspect to_s].include?(name) ? :bytes : :self
      NativeComponentAdapter::Method.new(name: name.to_sym, slot: record.fetch("slot"), arity: record.fetch("arity"), visibility: visibility.to_sym, result: result)
    end
    body = NativeComponentAdapter.source(root: :hmac_component, word: :hmac_state, api: api, methods: methods,
      owner_class: :"OpenSSL::HMAC",
      error_classes: %w[OpenSSL::HMACError OpenSSL::Digest::DigestError OpenSSL::OpenSSLError RuntimeError ArgumentError TypeError FrozenError])
    { body: body, names: methods.map { _1.name.to_s }, handles: handles, provider: provider }
  end
end
