require "minitest/autorun"
require "tmpdir"
require_relative "../../lib/indus"

class RequireExpansionTest < Minitest::Test
  def test_compiler_libraries_precede_host_libraries_without_losing_user_paths
    previous_path = ENV["INDUS_LOAD_PATH"]
    previous_cache = Indus.instance_variable_get(:@load_path)
    Dir.mktmpdir do |dir|
      File.write("#{dir}/monitor.rb", "require 'must_not_load_native_monitor'\n")
      File.write("#{dir}/custom_dependency.rb", "puts 4242\n")
      ENV["INDUS_LOAD_PATH"] = dir
      Indus.instance_variable_set(:@load_path, nil)
      monitor = Indus.expand_requires("require 'monitor'", dir)
      assert_includes monitor, "class Monitor"
      refute_includes monitor, "must_not_load_native_monitor"
      assert_includes Indus.expand_requires("require 'custom_dependency'", dir), "puts 4242"
    end
  ensure
    ENV["INDUS_LOAD_PATH"] = previous_path
    Indus.instance_variable_set(:@load_path, previous_cache)
  end

  def test_nested_failure_reports_dependency_chain
    Dir.mktmpdir do |dir|
      File.write("#{dir}/outer.rb", "require_relative 'inner'\n")
      File.write("#{dir}/inner.rb", "require_relative 'missing'\n")
      error = assert_raises(Indus::RequireError) do
        Indus.expand_requires("require_relative 'outer'\n", dir)
      end
      assert_includes error.message, "outer.rb -> inner.rb -> require_relative 'missing'"
    end
  end

  def test_required_file_is_expanded_once
    Dir.mktmpdir do |dir|
      File.write("#{dir}/part.rb", "puts 42\n")
      source = Indus.expand_requires("require_relative 'part'\nrequire_relative 'part'\n", dir)
      assert_equal 1, source.scan("puts 42").size
    end
  end

  def test_require_text_inside_literals_is_not_loaded
    source = "text = <<~TEXT\nrequire 'not_a_dependency'\nTEXT\nputs text\n"
    assert_equal source, Indus.expand_requires(source, Dir.pwd)
    source = %q{text = "require 'not_a_dependency'"}
    assert_equal source, Indus.expand_requires(source, Dir.pwd)
  end

  def test_semicolon_and_multiline_calls
    Dir.mktmpdir do |dir|
      File.write("#{dir}/part.rb", "puts 42\n")
      source = Indus.expand_requires("puts 1; require_relative(\n'part'\n); puts 2", dir)
      assert_includes source, "puts 42"
      refute_includes source, "require_relative"
      assert Prism.parse(source).success?
    end
  end

  def test_non_top_level_loading_is_left_for_reachability
    ["require 'set' if false", "def load_it; require 'set'; end", "module M; require 'set'; end"].each do |source|
      assert_equal source, Indus.expand_requires(source, Dir.pwd)
    end
  end

  def test_reachable_runtime_loading_refuses
    error = assert_raises(Indus::RequireError) do
      Indus.compile("def load_it; require 'not_installed'; end; load_it")
    end
    assert_includes error.message, 'require "not_installed"'
    assert_includes error.message, "runtime loading"
  end

  def test_unused_runtime_loading_does_not_resolve_dependency
    assert Indus.compile("def unused; require 'not_installed'; end; puts 42")
  end

  def test_computed_path_refuses
    error = assert_raises(Indus::RequireError) { Indus.expand_requires("require gets", Dir.pwd) }
    assert_includes error.message, "literal path"
  end

  def test_symlink_and_canonical_path_load_once
    Dir.mktmpdir do |dir|
      File.write("#{dir}/part.rb", "puts 42\n")
      File.symlink("part.rb", "#{dir}/alias.rb")
      source = Indus.expand_requires("require_relative 'part'; require_relative 'alias'", dir)
      assert_equal 1, source.scan("puts 42").size
    end
  end

  def test_file_metadata_is_resolved_before_splicing
    Dir.mktmpdir do |dir|
      path = "#{dir}/part.rb"
      File.write(path, "puts __FILE__\nputs __dir__\nputs __LINE__\n")
      source = Indus.expand_requires("require_relative 'part'\nputs __LINE__\n", dir, {}, file: "entry.rb")
      assert_includes source, path.dump
      assert_includes source, dir.dump
      assert_includes source, "puts 3"
      assert_includes source, "puts 2"
      refute_includes source, "__LINE__"
    end
  end

  def test_utf8_before_require_keeps_byte_offsets
    Dir.mktmpdir do |dir|
      File.write("#{dir}/part.rb", "puts 42\n")
      source = Indus.expand_requires("puts 'λ'; require_relative 'part'; puts '終'", dir)
      assert_includes source, "puts 'λ'"
      assert_includes source, "puts '終'"
      assert Prism.parse(source).success?
    end
  end

  def test_thread_library_exposes_bounded_mutex_but_not_queues
    source = Indus.expand_requires("require 'thread'\n", Dir.pwd)
    assert_includes source, "class Mutex"
    assert Indus.compile("require 'thread'\nmutex = Mutex.new\np mutex.try_lock\nmutex.unlock\n")
    error = assert_raises(RuntimeError) do
      Indus.compile("require 'thread'\nQueue.new\n")
    end
    assert_includes error.message, "interleaving is not supported"
  end

  def test_missing_library_does_not_dump_entire_load_path
    error = assert_raises(Indus::RequireError) do
      Indus.expand_requires("require 'indus_nonexistent_dependency_92847'\n", Dir.pwd)
    end
    assert_includes error.message, "indus_nonexistent_dependency_92847"
    assert_operator error.message.size, :<, 220
  end
end
