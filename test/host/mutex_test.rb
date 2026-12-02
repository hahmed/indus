require "minitest/autorun"
require "open3"

class MutexTest < Minitest::Test
  def setup
    namespace = Module.new
    context = Struct.new(:record)
    fibers = Class.new
    fibers.define_singleton_method(:current) { context.new(Fiber.current.object_id) }
    namespace.const_set(:Fiber, fibers)
    namespace.module_eval(File.read(File.expand_path("../../lib/indus/stdlib/thread.rb", __dir__)))
    @mutex = namespace.const_get(:Mutex).new
    @thread_error = namespace.const_get(:ThreadError)
  end

  def test_nonrecursive_ownership
    refute @mutex.locked?
    refute @mutex.owned?
    assert_same @mutex, @mutex.lock
    assert @mutex.owned?
    refute @mutex.try_lock
    assert_raises(@thread_error) { @mutex.lock }
    assert_same @mutex, @mutex.unlock
    assert_raises(@thread_error) { @mutex.unlock }
  end

  def test_other_fiber_cannot_acquire_or_unlock
    @mutex.lock
    Fiber.new do
      refute @mutex.owned?
      refute @mutex.try_lock
      assert_raises(@thread_error) { @mutex.unlock }
      assert_raises(NotImplementedError) { @mutex.lock }
    end.resume
    assert @mutex.owned?
    @mutex.unlock
  end

  def test_synchronize_result_exception_and_failed_recursive_acquisition
    assert_equal 42, @mutex.synchronize { 42 }
    refute @mutex.locked?
    assert_raises(RuntimeError) { @mutex.synchronize { raise "release" } }
    refute @mutex.locked?
    @mutex.lock
    assert_raises(@thread_error) { @mutex.synchronize { flunk "recursive entry" } }
    assert @mutex.owned?
    @mutex.unlock
  end

  def test_compiled_blocking_operations_refuse_without_unlocking
    compiler = File.expand_path("../../bin/indus", __dir__)
    source = <<~RUBY
      require "thread"
      mutex = Mutex.new
      mutex.lock
      begin
        Fiber.new { mutex.synchronize { puts "incorrect entry" } }.resume
      rescue NotImplementedError => error
        puts error.message
      end
      p mutex.owned?
      begin
        mutex.sleep(0)
      rescue NotImplementedError => error
        puts error.message
      end
      p mutex.owned?
      mutex.unlock
      p mutex.locked?
    RUBY
    out, err, status = Open3.capture3({ "INDUS_HEAP_MB" => "2" },
      "timeout", "-k", "2", "20", compiler, "-e", source)
    assert status.success?, err
    assert_equal "contended Mutex.lock requires scheduling; not supported yet\ntrue\nMutex.sleep requires scheduling; not supported yet\ntrue\nfalse\n", out
  end

  def test_sleep_refuses_without_unlocking
    @mutex.lock
    assert_raises(NotImplementedError) { @mutex.sleep(0) }
    assert @mutex.owned?
    @mutex.unlock
  end
end
