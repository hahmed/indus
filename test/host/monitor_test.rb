require "minitest/autorun"
require "open3"

class MonitorTest < Minitest::Test
  def setup
    namespace = Module.new
    context = Struct.new(:record)
    fibers = Class.new
    fibers.define_singleton_method(:current) { context.new(Fiber.current.object_id) }
    namespace.const_set(:Fiber, fibers)
    namespace.module_eval(File.read(File.expand_path("../../lib/indus/stdlib/monitor.rb", __dir__)))
    @namespace = namespace
    @monitor = namespace.const_get(:Monitor).new
    @thread_error = namespace.const_get(:ThreadError)
  end

  def test_recursive_ownership_and_release
    refute @monitor.mon_locked?
    assert @monitor.try_enter
    assert @monitor.try_enter
    assert @monitor.mon_owned?
    assert_nil @monitor.exit
    assert @monitor.mon_locked?
    @monitor.exit
    refute @monitor.mon_locked?
    assert_raises(@thread_error) { @monitor.exit }
  end

  def test_other_fiber_cannot_take_or_release_monitor
    @monitor.enter
    Fiber.new do
      refute @monitor.mon_owned?
      refute @monitor.try_enter
      assert_raises(@thread_error) { @monitor.exit }
      assert_raises(NotImplementedError) { @monitor.enter }
    end.resume
    assert @monitor.mon_owned?
    @monitor.exit
  end

  def test_synchronize_preserves_result_and_unlocks_on_exception
    assert_equal 42, @monitor.synchronize { 42 }
    refute @monitor.mon_locked?
    assert_raises(RuntimeError) { @monitor.synchronize { raise "release" } }
    refute @monitor.mon_locked?
  end

  def test_compiled_contention_refuses_without_releasing_the_owner
    compiler = File.expand_path("../../bin/indus", __dir__)
    source = <<~RUBY
      require "monitor"
      monitor = Monitor.new
      monitor.enter
      begin
        Fiber.new { monitor.synchronize { puts "incorrect entry" } }.resume
      rescue NotImplementedError => error
        puts error.message
      end
      p monitor.mon_owned?
      monitor.exit
      p monitor.mon_locked?
    RUBY
    out, err, status = Open3.capture3({ "INDUS_HEAP_MB" => "2" },
      "timeout", "-k", "2", "20", compiler, "-e", source)
    assert status.success?, err
    assert_equal "contended Monitor.enter requires scheduling; not supported yet\ntrue\nfalse\n", out
  end

  def test_included_mixin_initializes_and_unlocks
    klass = Class.new
    klass.include(@namespace.const_get(:MonitorMixin))
    object = klass.new
    assert_equal 42, object.synchronize { 42 }
    refute object.mon_locked?
    assert object.mon_try_enter
    assert object.mon_owned?
    object.mon_exit
    assert_raises(@thread_error) { object.send(:mon_initialize) }
    assert_raises(RuntimeError) { object.mon_synchronize { raise "release" } }
    refute object.mon_locked?
  end

  def test_condition_variables_refuse
    assert_raises(NotImplementedError) { @monitor.new_cond }
  end
end
