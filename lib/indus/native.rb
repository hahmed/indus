# Explicit native bindings for the opt-in in-process compiler boundary.
# No extension loading, general Ruby callback trampolines, or process-global symbol lookup.
require "fiddle"

module Indus
  module Native
    class Error < StandardError; end

    class Signature
      ARGUMENTS = %i[int32 size_t pointer].freeze
      RESULTS = [*ARGUMENTS, :void].freeze

      attr_reader :name, :arguments, :result, :address, :library

      def initialize(library, name, arguments:, result:)
        unless name.is_a?(String) && !name.empty? && !name.include?("\0")
          raise Error, "native symbol must be a nonempty String without NUL"
        end
        unless arguments.is_a?(Array) && arguments.size <= 9 && arguments.all? { ARGUMENTS.include?(_1) }
          raise Error, "native signature supports at most nine fixed int32/size_t/pointer arguments; no callbacks or variadics"
        end
        raise Error, "unsupported native result #{result.inspect}" unless RESULTS.include?(result)

        @library = library
        @name = name.dup.freeze
        @arguments = arguments.dup.freeze
        @result = result
        @address = library.symbol(@name)
        freeze
      end
    end

    class Library
      attr_reader :path

      def initialize(path)
        unless path.is_a?(String) && !path.empty? && !path.include?("\0")
          raise Error, "native library needs an explicit nonempty path without NUL"
        end
        @path = path.dup.freeze
        @handle = Fiddle.dlopen(@path)
      rescue Fiddle::DLError => error
        raise Error, "native library load failed: #{error.message}"
      end

      def symbol(name)
        @handle[name]
      rescue Fiddle::DLError => error
        raise Error, "native symbol #{name.inspect} unavailable: #{error.message}"
      end
    end

    Root = Struct.new(:key, :allocator, :release_key, :slot, keyword_init: true)
    Feature = Struct.new(:path, :source, keyword_init: true)

    class Registry
      def initialize
        @features = {}
        @callbacks = {}
        @word_layouts = {}
        @roots = {}
        @bindings = {}
        @sealed = false
      end

      def bind(key, library:, symbol:, arguments:, result:)
        raise Error, "native registry is sealed" if @sealed
        raise Error, "native binding key must be a Symbol" unless key.is_a?(Symbol)
        raise Error, "duplicate native binding #{key}" if @bindings.key?(key)
        raise Error, "native binding requires an owned Library" unless library.is_a?(Library)

        @bindings[key] = Signature.new(library, symbol, arguments: arguments, result: result)
      end

      def fetch(key)
        @bindings.fetch(key) { raise Error, "unregistered native binding #{key.inspect}" }
      end

      def root(key, allocate:, release:)
        raise Error, "native registry is sealed" if @sealed
        raise Error, "native root key must be an identifier Symbol" unless key.is_a?(Symbol) && /\A[a-zA-Z_]\w*\z/.match?(key.to_s)
        raise Error, "duplicate native root #{key}" if @roots.key?(key)
        allocator, destructor = fetch(allocate), fetch(release)
        unless allocator.result == :pointer && destructor.arguments == [:pointer] && destructor.result == :void
          raise Error, "native root needs pointer allocator and void(pointer) release"
        end
        unless allocator.library.equal?(destructor.library)
          raise Error, "native root allocator and release must share their owned library"
        end
        @roots[key] = Root.new(key: key, allocator: allocator, release_key: release, slot: :"__native_root_#{key}").freeze
      end

      # An explicit compiler adapter, never a CRuby extension initializer.
      def feature(name, path:)
        raise Error, "native registry is sealed" if @sealed
        unless name.is_a?(String) && /\A(?:[A-Za-z0-9_-]+\/)*[A-Za-z0-9_-]+\.so\z/.match?(name)
          raise Error, "native feature needs an exact relative .so name"
        end
        raise Error, "duplicate native feature #{name}" if @features.key?(name)
        raise Error, "native feature adapter needs a file path String" unless path.is_a?(String)
        canonical = File.realpath(path).freeze
        @features[name.dup.freeze] = Feature.new(path: canonical, source: File.read(canonical).freeze).freeze
      rescue SystemCallError => error
        raise Error, "native feature adapter unavailable: #{error.message}"
      end

      def find_feature(name) = @features[name]

      def callbacks = @callbacks.values
      def fetch_callback(key) = @callbacks.fetch(key) { raise Error, "unregistered native callback #{key.inspect}" }

      # A closed C-ABI leaf: returns one unchanged argument, never enters Ruby.
      def passthrough(key, arguments:, result:, argument: 0)
        raise Error, "native registry is sealed" if @sealed
        unless key.is_a?(Symbol) && /\A[a-zA-Z_]\w*\z/.match?(key.to_s) && !@callbacks.key?(key)
          raise Error, "native callback needs a unique identifier Symbol"
        end
        unless arguments.is_a?(Array) && (1..8).cover?(arguments.size) && arguments.all? { Signature::ARGUMENTS.include?(_1) } &&
            argument.is_a?(Integer) && argument >= 0 && argument < arguments.size && arguments[argument] == result
          raise Error, "native passthrough needs one to eight fixed words and an exactly matching return argument"
        end
        @callbacks[key] = { label: :"__native_callback:#{key}", argument: argument }.freeze
      end

      def word_layouts = @word_layouts.dup.freeze

      # Unsafe native words, not Ruby values or owned allocations.
      def words(class_name, *names)
        raise Error, "native registry is sealed" if @sealed
        unless class_name.is_a?(Symbol) && /\A[A-Z]\w*(?:::[A-Z]\w*)*\z/.match?(class_name.to_s)
          raise Error, "native words require a literal class identity"
        end
        unless names.any? && names.uniq == names && names.all? { _1.is_a?(Symbol) && /\A[a-zA-Z_]\w*\z/.match?(_1.to_s) }
          raise Error, "native words require unique identifier Symbols"
        end
        raise Error, "duplicate native word layout #{class_name}" if @word_layouts.key?(class_name)
        @word_layouts[class_name] = names.freeze
      end

      def roots = @roots.values
      def fetch_root(key) = @roots.fetch(key) { raise Error, "unregistered native root #{key.inspect}" }

      # Each signature retains its Library, which retains the actual dlopen handle.
      # No close API: a unit must never outlive its function addresses.
      def seal
        @sealed = true
        @features.freeze
        @callbacks.freeze
        @word_layouts.freeze
        @bindings.freeze
        @roots.freeze
        freeze
      end
    end
  end
end
