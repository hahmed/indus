require "minitest/autorun"
require "open3"
require "rbconfig"
require_relative "../../lib/indus"

class InternalAllocationBypassTest < Minitest::Test
  def test_rational_constant_path_new_and_allocate_match_cruby_even_with_shadowing_const
    source = <<~RUBY
      class Shadow
        Rational = 1
      end

      [
        -> { ::Rational.new },
        -> { ::Rational.allocate },
        -> { Object::Rational.new },
        -> { Object::Rational.allocate },
      ].each do |probe|
        begin
          probe.call
          puts "unexpected"
        rescue NoMethodError
          puts "NoMethodError"
        end
      end
    RUBY
    assert_matches_cruby(source)
  end

  def test_source_value_constant_path_new_and_allocate_refuse_even_with_shadowing_const
    source = <<~RUBY
      class Shadow
        IndusSourceValue = 1
      end

      seed = __native_managed_call(:ascii, "seed")
      [
        -> { ::IndusSourceValue.new("a", nil, 1) },
        -> { ::IndusSourceValue.allocate },
        -> { Object::IndusSourceValue.new("a", nil, 1) },
        -> { Object::IndusSourceValue.allocate },
      ].each do |probe|
        begin
          probe.call
          puts "unexpected"
        rescue NoMethodError
          puts "NoMethodError"
        end
      end
      puts seed
    RUBY
    unit = Indus.compile(source, native: source_value_registry)
    assert_equal "#{"NoMethodError\n" * 4}seed\n", run_stdout(unit)
  end

  def test_bare_new_in_singleton_of_internal_allocation_subclass_refuses
    source = <<~RUBY
      class BadRat < Rational
        def self.make
          new
        end
      end

      class BadSrc < IndusSourceValue
        def self.make
          new("a", nil, 1)
        end
      end

      seed = __native_managed_call(:ascii, "seed")

      begin
        BadRat.make
        puts "unexpected-rat"
      rescue NoMethodError
        puts "NoMethodError-rat"
      end

      begin
        BadSrc.make
        puts "unexpected-src"
      rescue NoMethodError
        puts "NoMethodError-src"
      end
      puts seed
    RUBY
    unit = Indus.compile(source, native: source_value_registry)
    assert_equal "NoMethodError-rat\nNoMethodError-src\nseed\n", run_stdout(unit)
  end

  def test_time_constant_path_allocation_refuses_even_with_shadowing_const
    [
      "class Shadow; Time = 1; end; ::Time.new",
      "class Shadow; Time = 1; end; ::Time.allocate",
      "class Shadow; Time = 1; end; Object::Time.new",
      "class Shadow; Time = 1; end; Object::Time.allocate",
    ].each do |source|
      error = assert_raises(Indus::RequireError, source) { Indus.compile(source) }
      assert_includes error.message, "Time native payload allocation unsupported"
    end
  end

  def test_trusted_prelude_source_value_allocation_remains_intact
    source = <<~RUBY
      value = __native_managed_call(:ascii, "A")
      __native_managed_call(:freeze_string, value)
      puts value
      puts value.frozen?
      puts value.encoding.name
    RUBY
    unit = Indus.compile(source, native: source_value_registry)
    assert_equal "A\ntrue\nUS-ASCII\n", run_stdout(unit)
  end

  private
    def source_value_registry
      Indus::Native::Registry.new.tap do |registry|
        registry.managed_bind(:ascii, operation: :permanent_usascii_string)
        registry.managed_bind(:freeze_string, operation: :permanent_freeze_string)
        registry.managed_bind(:freeze_array, operation: :permanent_freeze_string_array)
      end
    end

    def assert_matches_cruby(source)
      want, err, status = Open3.capture3(RbConfig.ruby, "-e", source)
      assert status.success?, err
      unit = Indus.compile(source)
      assert_equal want, run_stdout(unit)
    end

    def run_stdout(unit)
      reader, writer = IO.pipe
      pid = fork do
        reader.close
        $stdout.reopen(writer)
        writer.close
        Indus::Metal.run(unit)
      end
      writer.close
      output = reader.read
      reader.close
      _, status = Process.wait2(pid)
      assert status.success?, "compiled program failed (status=#{status.inspect})"
      output
    end
end
