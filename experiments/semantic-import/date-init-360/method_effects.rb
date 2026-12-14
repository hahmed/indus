# Ruby C-API effects, distinct from the source spelling of rb_define_method.
module DateInit360MethodEffects
  # This closed Date source uses two of CRuby's instance-only private lifecycle
  # names. Unknown/new special cases need source review + an independent oracle.
  PRIVATE_LIFECYCLE = %w[initialize initialize_copy].freeze

  def self.for(row)
    op = row.fetch("ir_op")
    case op.first
    when "define_method_refusal"
      scope, owner, name, _, arity = op.drop(1)
      raise "unknown method API" unless %w[method private_method singleton_method].include?(scope)
      kind = scope == "singleton_method" ? :singleton : :instance
      visibility = scope == "private_method" || kind == :instance && PRIVATE_LIFECYCLE.include?(name) ? :private : :public
    when "reopen_core_method_refusal"
      owner, name, _, arity = op.drop(1)
      kind, visibility = :instance, :public
    else
      return nil
    end
    {owner: owner.to_sym, name: name.to_sym, kind: kind, arity: arity, visibility: visibility,
      source_function: row.fetch("source_function").fetch("name").to_sym}
  end

  def self.reference(rows)
    gem "date", "= 3.6.0"
    require "date"
    raise "reference Date version" unless Date::VERSION == "3.6.0"
    extension = $LOADED_FEATURES.find { File.basename(_1) == "date_core.bundle" } or raise "reference native Date missing"
    spec = Gem.loaded_specs.fetch("date")
    source = File.join(spec.full_gem_path, "ext/date/date_core.c")
    wrapper = File.join(spec.full_gem_path, "lib/date.rb")
    raise "reference original Date source changed" unless Digest::SHA256.file(source).hexdigest == DateInit360Import::SOURCE_SHA
    raise "reference original wrapper changed" unless Digest::SHA256.file(wrapper).hexdigest == Digest::SHA256.file(File.join(__dir__, "vendor/date.rb")).hexdigest
    effects = rows.filter_map do |row|
      effect = self.for(row)
      next unless effect
      klass = Object.const_get(effect.fetch(:owner))
      table = effect.fetch(:kind) == :singleton ? klass.singleton_class : klass
      name = effect.fetch(:name)
      visibility = %i[public private protected].find { table.public_send(:"#{_1}_method_defined?", name) }
      arity = table.instance_method(name).arity
      raise "CRuby effect mismatch #{row.fetch('order')} #{effect.inspect}: #{visibility}/#{arity}" unless visibility == effect.fetch(:visibility) && arity == effect.fetch(:arity)
      {order: row.fetch("order"), **effect}
    end
    raise "closed 147 reference method effects" unless effects.size == 147
    {role: "INDEPENDENT_CRUBY_ARITY_VISIBILITY_NOT_NATIVE_BODY_VM_EXECUTION", ruby: RUBY_DESCRIPTION,
      source_sha256: Digest::SHA256.file(source).hexdigest, wrapper_sha256: Digest::SHA256.file(wrapper).hexdigest,
      extension_sha256: Digest::SHA256.file(extension).hexdigest, checks: effects.size, effects: effects}
  end
end
