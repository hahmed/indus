# Closed Date source-native registration -> CORE binding adapter, not a plugin API.
require_relative "source_details"
require_relative "method_effects"

class DateInit360Bindings
  attr_reader :manifest, :entries

  def initialize(registry:, prepared:, profile_sha:, records:, through:)
    @registry = registry
    @records = records
    @through = through
    @manifest = JSON.parse(File.read(File.join(prepared, "methods.json")))
    @manifest.fetch("inputs").each { |path, sha| raise "native binding producer changed" unless Digest::SHA256.file(File.join(__dir__, path)).hexdigest == sha }
    @manifest.fetch("artifacts").each { |path, sha| raise "native binding artifact changed" unless Digest::SHA256.file(File.join(prepared, path)).hexdigest == sha }
    raise "native binding source/profile changed" unless @manifest.fetch("source_sha256") == DateInit360Import::SOURCE_SHA && @manifest.fetch("profile_sha256") == profile_sha
    @native_rows = records.select { %w[define_alloc_refusal define_method_refusal reopen_core_method_refusal undef_singleton_method].include?(_1.fetch("ir_op").first) }
    raise "native binding inventory changed" unless @native_rows == @manifest.fetch("operations")
    effects = @native_rows.filter_map { |row| effect = DateInit360MethodEffects.for(row); {order: row.fetch("order"), **effect} if effect }
    raise "native visibility/arity oracle changed" unless JSON.parse(JSON.generate(effects)) == @manifest.fetch("cruby_method_effects").fetch("effects")
    library = Indus::Native::Library.new(File.join(prepared, "inventory.dylib"))
    {open: [[], :pointer], close: [[:pointer], :void], register: [[:pointer, :size_t, :size_t], :size_t], verify: [[:pointer, :size_t, :size_t], :size_t], count: [[:pointer], :size_t]}.each do |name, (arguments, result)|
      registry.bind(:"dm_#{name}", library: library, symbol: "dm_#{name}", arguments: arguments, result: result)
    end
    registry.root(:date_binding_inventory, allocate: :dm_open, release: :dm_close)
    registry.imported_class(:DateTime) if through >= 139
    @entries = @native_rows.select { _1.fetch("order") <= through }.to_h do |row|
      order = row.fetch("order")
      op = row.fetch("ir_op")
      site = "#{DateInit360Import::SOURCE_SHA}_#{row.fetch('source').fetch('offset')}"
      if op.first == "undef_singleton_method"
        key = :"source_singleton_undef_#{site}"
        entry = registry.singleton_undef(key, owner: :DateTime, name: op.fetch(2).to_sym)
      else
        getter = :"source_callback_#{site}"
        registry.bind(getter, library: library, symbol: "dm_callback_#{order}", arguments: [:pointer], result: :pointer)
        if op.first == "define_alloc_refusal"
          key = :"source_allocator_#{site}"
          entry = registry.unavailable_allocator(key, owner: op.fetch(1).to_sym, source_function: row.fetch("source_function").fetch("name").to_sym, callback_key: getter)
        else
          effect = DateInit360MethodEffects.for(row)
          key = :"source_method_#{site}"
          entry = registry.deferred_method(key, **effect, callback_key: getter)
        end
      end
      [order, entry]
    end
  end

  def emit
    lines = ["__native_root_allocate(:date_binding_inventory)"]
    context = "__native_root_address(:date_binding_inventory)"
    count = 0
    @records[32..].take_while { _1.fetch("order") <= @through }.each do |row|
      order = row.fetch("order")
      if row.fetch("ir_op").first == "define_class"
        raise "unexpected later source class" unless row.fetch("ir_op") == ["define_class", "DateTime", "Date"]
        lines += ["class DateTime < Date; end", "raise 'DateTime superclass' unless DateTime.superclass.name == 'Date'"]
        next
      end
      if order == 175
        # Reopen the canonical seeded Time namespace, never substitute a class.
        lines << "class Time; end"
        lines << "raise 'canonical Time namespace' unless Time.name == 'Time' && Time.superclass.name == 'Object' && Time.ancestors.include?(Comparable)"
      end
      entry = @entries.fetch(order)
      owner = entry.owner
      if order == 34
        lines << "raise 'method prematurely active' if Date.respond_to?(:valid_jd?)"
      elsif order == 146
        lines << "raise 'missing inherited today before undef' unless DateTime.respond_to?(:today)"
      end
      lines << "raise 'original C registration #{order}' unless __native_call(:dm_register, #{context}, #{order}, __handle(#{owner.inspect})) == 0"
      lines << "raise 'original C tuple #{order}' unless __native_call(:dm_verify, #{context}, #{order}, __handle(#{owner.inspect})) == 0"
      count += 1
      lines << "raise 'native source count #{order}' unless __native_call(:dm_count, #{context}) == #{count}"
      if row.fetch("ir_op").first == "undef_singleton_method"
        lines << "__native_singleton_undef(#{entry.key.inspect})"
        lines << "raise 'undef presence' if DateTime.respond_to?(:today)"
        # MUST execute this call path. Flag-only proof is insufficient.
        lines << "begin; DateTime.today; raise 'undef ancestor fallback'; rescue NoMethodError; end"
      else
        primitive = row.fetch("ir_op").first == "define_alloc_refusal" ? :__native_allocator_register : :__native_method_register
        expression = "#{primitive}(#{entry.key.inspect}, __native_call(#{entry.callback_key.inspect}, #{context}))"
        lines << expression
        unless row.fetch("ir_op").first == "define_alloc_refusal"
          predicate = if entry.kind == :singleton
            "#{owner}.respond_to?(#{entry.name.inspect})"
          elsif entry.visibility == :private
            "#{owner}.private_method_defined?(#{entry.name.inspect})"
          else
            "#{owner}.public_method_defined?(#{entry.name.inspect})"
          end
          lines << "raise 'method activation #{order}' unless #{predicate}"
          if entry.kind == :instance && entry.visibility == :private
            lines << "raise 'private method leaked public #{order}' if #{owner}.public_method_defined?(#{entry.name.inspect})"
          end
          if order == 34
            lines << "GC.start"
            lines << "begin; #{expression}; raise 'duplicate method accepted'; rescue RuntimeError => error; raise 'duplicate method diagnostic' unless error.message == 'native method already registered'; end"
          end
        end
      end
    end
    lines
  end

  def audit(unit)
    @entries.map do |order, entry|
      if entry.respond_to?(:slot)
        attribute = entry.respond_to?(:kind) ? :method_registration : :allocator_registration
        stores = unit.funcs.flat_map(&:all).select { _1.op == :gset && _1.public_send(attribute) == entry }
        expected = order == 34 ? 2 : 1
        raise "wrong callback publication #{order}" unless stores.size == expected && stores.all? { _1.args[1].op == :native_call && _1.args[1].ty == :int && _1.args[1].args[0].equal?(@registry.fetch(entry.callback_key)) }
        slots = [entry.slot, entry.active_slot]
      else
        slots = [entry.active_slot]
      end
      slots.each { |slot| raise "scanned code/activation word" if unit.asm.gc_globals.any? { _1[0] == unit.globals.fetch(slot) } }
      { order: order, descriptor: entry.to_h, slots: slots.to_h { [_1, unit.globals.fetch(_1)] } }
    end
  end
end
