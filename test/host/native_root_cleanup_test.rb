require "minitest/autorun"
require "tmpdir"
require "open3"
require "rbconfig"
require_relative "../../lib/indus"

class NativeRootCleanupTest < Minitest::Test
  def setup
    @directory = Dir.mktmpdir("indus-root-cleanup")
    @library = File.join(@directory, "root.dylib")
    fixture = File.expand_path("../../experiments/openssl-boundary/root_lifetime.c", __dir__)
    flags = RUBY_PLATFORM.include?("darwin") ? ["-dynamiclib"] : ["-shared", "-fPIC"]
    raise "fixture compilation failed" unless system("clang", *flags, fixture, "-o", @library)
    @runner = File.join(@directory, "run.rb")
    compiler = File.expand_path("../../lib/indus", __dir__)
    File.write(@runner, <<~RUBY)
      require #{compiler.inspect}
      library = Indus::Native::Library.new(ARGV.fetch(0))
      registry = Indus::Native::Registry.new
      registry.bind(:allocate, library: library, symbol: "indus_root_alloc", arguments: [:size_t], result: :pointer)
      registry.bind(:null, library: library, symbol: "indus_root_null", arguments: [:size_t], result: :pointer)
      registry.bind(:release, library: library, symbol: "indus_root_release", arguments: [:pointer], result: :void)
      registry.root(:buffer, allocate: ARGV.fetch(1).to_sym, release: :release)
      registry.bind(:release_second, library: library, symbol: "indus_root_release_second", arguments: [:pointer], result: :void)
      registry.root(:second, allocate: :allocate, release: :release_second)
      Indus::Metal.run(Indus.compile(File.read(ARGV.fetch(2)), native: registry))
    RUBY
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def run_source(source, allocator: "allocate")
    path = File.join(@directory, "program.rb")
    File.write(path, source)
    Open3.capture3({ "INDUS_HEAP_MB" => "2" }, "timeout", "-k", "2", "40", RbConfig.ruby, @runner, @library, allocator, path)
  end

  def test_later_constant_initializer_failure_releases_prior_allocation
    out, err, status = run_source(<<~RUBY)
      module NativeRoots
        HANDLE = __native_root_allocate(:buffer, 64)
      end
      GC.start
      module LaterBootstrap
        VALUE = raise "later initializer failed"
      end
    RUBY
    refute status.success?
    assert_equal "native-release\n", out
    assert_includes err, "later initializer failed"
  end

  def test_constructor_failure_before_constant_assignment_releases_allocation
    out, err, status = run_source(<<~RUBY)
      class BootstrapOwner
        def initialize
          @pointer = __native_root_allocate(:buffer, 64)
          GC.start
          raise "constructor failed before publication"
        end
      end
      module NativeRoots
        OWNER = BootstrapOwner.new
      end
    RUBY
    refute status.success?
    assert_equal "native-release\n", out
    assert_includes err, "constructor failed before publication"
  end

  def test_duplicate_allocation_refuses_before_overwriting_owned_pointer
    out, err, status = run_source(<<~RUBY)
      __native_root_allocate(:buffer, 64)
      __native_root_allocate(:buffer, 64)
    RUBY
    refute status.success?
    assert_equal "native-release\n", out
    assert_includes err, "native root already allocated"
  end

  def test_multiple_roots_release_in_reverse_registration_order
    out, err, status = run_source(<<~RUBY)
      __native_root_allocate(:second, 64)
      __native_root_allocate(:buffer, 64)
      raise "both allocated"
    RUBY
    refute status.success?
    assert_equal "second-release\nnative-release\n", out
    assert_includes err, "both allocated"
  end

  def test_null_allocator_is_not_released
    out, err, status = run_source('__native_root_allocate(:buffer, 64); raise "allocation failed"', allocator: "null")
    refute status.success?
    assert_equal "", out
    assert_includes err, "allocation failed"
  end

  def test_root_calls_refuse_unknown_dynamic_and_nonword_arguments
    [
      '__native_root_allocate(:missing, 64)',
      'key = :buffer; __native_root_allocate(key, 64)',
      '__native_root_allocate(:buffer)',
      '__native_root_allocate(:buffer, "managed")',
      '__native_root_allocate(:buffer, 64) { puts "discarded" }',
    ].each do |source|
      out, err, status = run_source(source)
      refute status.success?, source
      assert_equal "", out
      assert_includes err, "native"
    end
  end

  def test_registered_but_unallocated_root_has_no_destructor_call
    out, err, status = run_source('puts "no allocation"')
    assert status.success?, err
    assert_equal "no allocation\n", out
  end

  def test_root_registration_validates_ownership_signatures_and_sealing
    library = Indus::Native::Library.new(@library)
    registry = Indus::Native::Registry.new
    registry.bind(:allocate, library: library, symbol: "indus_root_alloc", arguments: [:size_t], result: :pointer)
    registry.bind(:release, library: library, symbol: "indus_root_release", arguments: [:pointer], result: :void)
    registry.bind(:bad, library: library, symbol: "indus_root_alloc", arguments: [:size_t], result: :size_t)
    assert_raises(Indus::Native::Error) { registry.root(:bad, allocate: :bad, release: :release) }
    assert_raises(Indus::Native::Error) { registry.root(:"bad-name", allocate: :allocate, release: :release) }
    registry.root(:buffer, allocate: :allocate, release: :release)
    assert_raises(Indus::Native::Error) { registry.root(:buffer, allocate: :allocate, release: :release) }
    registry.seal
    assert_raises(Indus::Native::Error) { registry.root(:second, allocate: :allocate, release: :release) }
  end

  def test_direct_exit_refuses_instead_of_bypassing_cleanup
    out, err, status = run_source('__native_root_allocate(:buffer, 64); __sys_exit(0)')
    refute status.success?
    assert_equal "", out
    assert_includes err, "direct process exit"
  end

  def test_early_main_return_refuses_instead_of_bypassing_cleanup
    out, err, status = run_source('__native_root_allocate(:buffer, 64); return')
    refute status.success?
    assert_equal "", out
    assert_includes err, "early main return"
  end
end
