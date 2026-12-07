require "minitest/autorun"
require_relative "../../lib/indus"

class ModuleHooksTest < Minitest::Test
  BASE = <<~RUBY
    module CodecHooks
      module ClassMethods
        def label; "codec"; end
      end
      def self.included(base)
        base.extend(ClassMethods)
      end
    end
    class Envelope
      class Old; end
      deprecate_constant :Old
      include CodecHooks
    end
    puts Envelope.label
  RUBY

  def test_unproven_hook_effects_and_overrides_refuse
    hooks = [
      'base.extend(ClassMethods) { puts "effect" }',
      'puts "effect"; base.extend(ClassMethods)',
      'base = Object; base.extend(ClassMethods)',
      'base.extend(Object.const_get(:ClassMethods))',
    ]
    sources = hooks.map { |body| BASE.sub('base.extend(ClassMethods)', body) }
    sources << BASE.sub('included(base)', 'included(base, other = puts("effect"))')
    sources << BASE.sub('included(base)', 'included(base, &block)')
    sources << BASE.sub('included(base)', 'included(*base)')
    sources << BASE.sub('include CodecHooks', 'def self.extend(mod); puts "override"; end; include CodecHooks')
    sources << BASE.sub('include CodecHooks', 'def self.include(mod); puts "override"; end; include CodecHooks')
    sources << BASE.sub('include CodecHooks', 'def self.append_features(mod); puts "override"; end; include CodecHooks')
    sources << BASE.sub('include CodecHooks', 'def self.extend_object(mod); puts "override"; end; include CodecHooks')
    sources << BASE + 'module CodecHooks; def self.included(base); base.extend(ClassMethods); end; end'
    sources << BASE.sub('base.extend(ClassMethods)', 'base.extend(ClassMethods); base.extend(ClassMethods)')
    sources << BASE.sub('include CodecHooks', 'include CodecHooks; include CodecHooks')
    sources << BASE.sub('include CodecHooks', 'include CodecHooks; extend CodecHooks::ClassMethods')
    sources << BASE.sub('class Envelope', 'class Envelope < Object')
    sources << BASE + 'class Envelope; end'
    sources << BASE + 'module CodecHooks::ClassMethods; def another; 1; end; end'
    sources << BASE.sub('def label;', 'include Enumerable; def label;')
    sources << <<~RUBY
      module LateHooks
        module ClassMethods; def label; "late"; end; end
      end
      class Envelope
        class Old; end
        deprecate_constant :Old
        include LateHooks
      end
      module LateHooks
        def self.included(base); base.extend(ClassMethods); end
      end
      puts Envelope.label
    RUBY
    sources.each do |source|
      assert_raises(StandardError, source) { Indus.compile(source) }
    end
  end
end
