require "minitest/autorun"
require "tmpdir"
require "rbconfig"
require "fileutils"
require "json"
require "open3"
require_relative "../../lib/indus"
require_relative "../../experiments/semantic-import/etc-nprocessors/profile"
require_relative "../../experiments/semantic-import/etc-nprocessors/prepare"
require_relative "../../experiments/semantic-import/etc-nprocessors/component"

class EtcComponentTest < Minitest::Test
  def setup
    @work = Dir.mktmpdir("indus-etc-component")
    @headers = RbConfig::CONFIG.fetch("rubyhdrdir")
    @profile = EtcProfile.run(File.join(@work, "profile"), @headers)
    @prepared = File.join(@work, "prepared")
    EtcPrepare.run(@profile, @prepared)
  end

  def teardown
    FileUtils.rm_rf(@work)
  end

  def test_full_init_etc_constants_and_structs_match_cruby
    profile = JSON.parse(File.read(@profile))
    init_effects = profile.fetch("init_effects")
    constants = init_effects.fetch("constants")
    assert_equal 155, constants.size

    cruby_json = cruby_output(<<~RUBY)
      require "etc"
      require "json"
      consts = Etc.constants(false).select { |c| c.to_s.start_with?("SC_", "CS_", "PC_") }.sort.to_h do |c|
        [c.to_s, Etc.const_get(c)]
      end
      puts JSON.generate({
        version: Etc::VERSION,
        constants: consts,
        passwd_members: Etc::Passwd.members.map(&:to_s),
        group_members: Etc::Group.members.map(&:to_s),
      })
    RUBY
    oracle = JSON.parse(cruby_json)

    assert_equal oracle.fetch("version"), init_effects.fetch("version")
    assert_equal oracle.fetch("constants"), constants
    structs = init_effects.fetch("structs").to_h { |s| [s.fetch("name"), s.fetch("members")] }
    assert_equal oracle.fetch("passwd_members"), structs.fetch("Passwd")
    assert_equal oracle.fetch("group_members"), structs.fetch("Group")

    manifest = JSON.parse(File.read(File.join(@prepared, "manifest.json")))
    inventory = manifest.fetch("init_inventory")
    assert_equal ["Etc.nprocessors"], inventory.fetch("admitted_native_bodies")
    assert_equal 21, inventory.fetch("unadmitted_native_bodies").size
  end

  def test_nprocessors_constants_structs_and_repeat_require_match_cruby_on_both_heaps
    program = <<~RUBY
      require "etc"
      require "etc"
      require "etc.so"
      puts Etc::VERSION
      puts Etc::VERSION.frozen?
      puts Etc::SC_NPROCESSORS_ONLN
      puts Etc::SC_ARG_MAX
      puts Etc::PC_NAME_MAX
      puts Etc::Passwd.members.join(",")
      puts Etc::Group.members.join(",")
      puts Etc.nprocessors

      class CounterHost
        include Etc
        def count
          nprocessors
        end
      end

      puts CounterHost.new.count
      0
    RUBY

    registry = fresh_registry
    expanded = Indus.expand_requires(program, @work, {}, native: registry)
    assert_equal 1, expanded.scan("module Etc").size
    assert_equal 2, expanded.scan(/^false$/).size

    expected = cruby_output(program)
    assert_equal expected, run_indus(program, heap_mb: nil)
    assert_equal expected, run_indus(program, heap_mb: 2)
  end

  def test_literal_rails_etc_frontier_probe_matches_cruby_on_both_heaps
    probe_path = File.expand_path("../../experiments/semantic-import/date-init/probes/rails_etc_frontier.rb", __dir__)
    program = File.read(probe_path)

    expected = cruby_output(program)
    assert_equal "Etc.nprocessors: positive Integer\n", expected
    assert_equal expected, run_indus(program, heap_mb: nil)
    assert_equal expected, run_indus(program, heap_mb: 2)
  end

  def test_unadmitted_etc_methods_explicitly_refuse
    [
      ["Etc.uname", "require 'etc'\nEtc.uname\n"],
      ["Etc.getlogin", "require 'etc'\nEtc.getlogin\n"],
      ["Etc.sysconf", "require 'etc'\nEtc.sysconf(Etc::SC_ARG_MAX)\n"],
      ["Etc::Passwd.each", "require 'etc'\nEtc::Passwd.each\n"],
      ["Etc::Group.each", "require 'etc'\nEtc::Group.each\n"],
      ["Etc::Passwd.new", "require 'etc'\nEtc::Passwd.new\n"],
      ["Etc::Group.new", "require 'etc'\nEtc::Group.new\n"],
      ["IO#pathconf", "require 'etc'\nIO.new.pathconf(Etc::PC_NAME_MAX)\n"],
    ].each do |label, source|
      error = assert_raises(StandardError, "expected refusal for #{label}") do
        Indus.compile(source, native: fresh_registry)
      end
      assert_includes error.message, "unsupported native operation: #{label}"
    end
  end

  def test_wrong_arity_for_nprocessors_raises_argument_error
    program = <<~RUBY
      require "etc"
      begin
        Etc.nprocessors(1)
        puts "unexpected"
      rescue ArgumentError
        puts "ArgumentError"
      end
      0
    RUBY

    expected = cruby_output(program)
    assert_equal "ArgumentError\n", expected
    assert_equal expected, run_indus(program, heap_mb: nil)
  end

  def test_included_nprocessors_is_private_and_refuses_explicit_receiver
    program = <<~RUBY
      require "etc"
      class CounterHost
        include Etc
      end
      begin
        CounterHost.new.nprocessors
        puts "unexpected"
      rescue NoMethodError
        puts "NoMethodError"
      end
      0
    RUBY

    expected = cruby_output(program)
    assert_equal "NoMethodError\n", expected
    assert_equal expected, run_indus(program, heap_mb: nil)
  end

  def test_sysconf_failure_refuses_uncatchably_with_errno_and_root_cleanup
    fail_c = File.join(@work, "fail_etc.c")
    fail_lib = File.join(@work, "fail_etc.dylib")
    File.write(fail_c, <<~C)
      #include <stdint.h>
      #include <stdio.h>
      #include <stdlib.h>

      void *test_root_open(void) { return malloc(16); }
      void test_root_close(void *p) {
        if (p) {
          free(p);
          fprintf(stderr, "etc-test-root: closed=1\\n");
          fflush(stderr);
        }
      }
      int64_t etc_component_nprocessors(void) { return -1; }
      int32_t etc_component_last_failed(void) { return 1; }
      int32_t etc_component_last_errno(void) { return 22; }
    C
    out, err, status = Open3.capture3("clang", "-dynamiclib", "-O2", "-std=c11", fail_c, "-o", fail_lib)
    assert status.success?, "test failure dylib build failed: #{out}#{err}"

    registry = Indus::Native::Registry.new
    library = Indus::Native::Library.new(fail_lib)
    registry.bind(:test_root_open, library: library, symbol: "test_root_open", arguments: [], result: :pointer)
    registry.bind(:test_root_close, library: library, symbol: "test_root_close", arguments: [:pointer], result: :void)
    registry.root(:etc_test_root, allocate: :test_root_open, release: :test_root_close)
    registry.bind(:etc_nprocessors, library: library, symbol: "etc_component_nprocessors", arguments: [], result: :size_t)
    registry.bind(:etc_last_failed, library: library, symbol: "etc_component_last_failed", arguments: [], result: :int32)
    registry.bind(:etc_last_errno, library: library, symbol: "etc_component_last_errno", arguments: [], result: :int32)
    registry.feature("etc.so", path: File.join(@prepared, "etc.rb"))
    registry.feature_alias("etc", of: "etc.so")

    program = <<~RUBY
      require "etc"
      __native_root_allocate(:etc_test_root)
      begin
        puts Etc.nprocessors
        puts "UNEXPECTED_RETURN"
      rescue Exception => e
        puts "CAUGHT:\#{e.class}"
      end
      0
    RUBY

    unit = Indus.compile(program, native: registry)
    stdout_path = File.join(@work, "fail.stdout")
    stderr_path = File.join(@work, "fail.stderr")
    pid = fork do
      STDOUT.reopen(stdout_path, "w")
      STDERR.reopen(stderr_path, "w")
      Indus::Metal.run(unit)
      exit!(0)
    end
    _, child_status = Process.wait2(pid)

    assert_equal 1, child_status.exitstatus
    assert_equal "", File.read(stdout_path)
    stderr_text = File.read(stderr_path)
    assert_includes stderr_text, "Etc.nprocessors: sysconf(_SC_NPROCESSORS_ONLN) failed (errno=22); SystemCallError unsupported"
    assert_includes stderr_text, "etc-test-root: closed=1"
  end

  def test_without_etc_component_require_etc_still_refuses
    assert_raises(Indus::RequireError) do
      Indus.compile("require 'etc'\nEtc.nprocessors\n", native: Indus::Native::Registry.new)
    end
  end

  def test_sealed_manifest_refuses_tampered_artifacts
    tamper_and_check("etc_nprocessors.dylib") { |p| File.binwrite(p, File.binread(p) + "\x00") }
    tamper_and_check("etc.rb") { |p| File.write(p, File.read(p) + "\n# tampered\n") }
    tamper_and_check("etc_nprocessors.c") { |p| File.write(p, File.read(p) + "\n/* tampered */\n") }
    tamper_and_check("manifest.json") do |p|
      data = JSON.parse(File.read(p))
      data["role"] = "tampered_role"
      File.write(p, JSON.pretty_generate(data))
    end
  end

  def test_sealed_profile_mismatch_refuses
    copy = File.join(@work, "tampered-profile")
    FileUtils.cp_r(@prepared, copy)
    tampered_profile = File.join(copy, "bad-profile.json")
    File.write(tampered_profile, File.read(@profile) + "\n")
    manifest_path = File.join(copy, "manifest.json")
    data = JSON.parse(File.read(manifest_path))
    data["profile_path"] = tampered_profile
    File.write(manifest_path, JSON.pretty_generate(data))

    assert_raises(RuntimeError) do
      EtcComponent.install(Indus::Native::Registry.new, prepared: copy)
    end
  end

  private
    def fresh_registry
      registry = Indus::Native::Registry.new
      EtcComponent.install(registry, prepared: @prepared)
      registry
    end

    def cruby_output(program)
      stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", program)
      assert status.success?, "CRuby failed: #{stderr}"
      stdout
    end

    def run_indus(program, heap_mb:)
      registry = fresh_registry
      unit = Indus.compile(program, native: registry)
      output_file = File.join(@work, "indus-#{heap_mb || 'plain'}-#{rand(1_000_000)}.stdout")
      previous_heap = ENV["INDUS_HEAP_MB"]
      if heap_mb
        ENV["INDUS_HEAP_MB"] = heap_mb.to_s
      else
        ENV.delete("INDUS_HEAP_MB")
      end

      STDOUT.flush
      saved = STDOUT.dup
      status = nil
      begin
        STDOUT.reopen(output_file, "w")
        status = Indus::Metal.run(unit)
        STDOUT.flush
      ensure
        STDOUT.reopen(saved)
        saved.close
        if previous_heap.nil?
          ENV.delete("INDUS_HEAP_MB")
        else
          ENV["INDUS_HEAP_MB"] = previous_heap
        end
      end

      assert_equal 0, status, "Indus::Metal.run returned #{status}"
      File.binread(output_file)
    end

    def tamper_and_check(filename)
      copy = File.join(@work, "tamper-#{filename}-#{rand(1_000_000)}")
      FileUtils.cp_r(@prepared, copy)
      yield File.join(copy, filename)
      assert_raises(RuntimeError) do
        EtcComponent.install(Indus::Native::Registry.new, prepared: copy)
      end
    end
end
