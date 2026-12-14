# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"

class RackRequestAcceptanceTest < Minitest::Test
  PINNED_RACK_VERSION = "3.2.7"
  ROOT = File.expand_path("../..", __dir__)
  PROGRAM = File.join(ROOT, "test/fixtures/rack_request/run_acceptance.rb")
  INDUS_BIN = File.join(ROOT, "bin/indus")

  def test_cruby_oracle_preserves_status_headers_body_env_and_errors
    rack_lib = resolve_pinned_rack_lib!
    stdout, stderr, status = run_cruby(rack_lib)

    assert status.success?, "CRuby oracle failed (exit #{status.exitstatus}): #{stderr}"
    assert_includes stdout, "rack_version=#{PINNED_RACK_VERSION}"
    assert_includes stdout, "=== unauth_post ===\nhas_entity_headers=true:true\nstatus=302\n"
    assert_includes stdout, "header location=http://example.org/session/new\n"
    assert_includes stdout, "=== read_only_post ===\nhas_entity_headers=true:true\nstatus=401\n"
    assert_includes stdout, "=== cross_site_post ===\nhas_entity_headers=true:true\nstatus=422\n"
    assert_includes stdout, "=== write_post ===\nhas_entity_headers=true:true\nstatus=201\n"
    assert_includes stdout, "header location=/42/boards/1/columns/1.json\n"
    assert_includes stdout, 'body={"id":1,"tenant":"/42","payload":{"column":{"name":"In Review"}}}'
    assert_includes stdout, "=== read_get ===\nhas_entity_headers=false:false\nstatus=200\n"
    assert_includes stdout, 'body=[{"column":{"name":"In Review"}}]'
    assert_includes stdout, "=== get_stream ===\nhas_entity_headers=false:false\nstatus=200\n"
    assert_includes stdout, "body=chunk-1:chunk-2:/42\nbody_closed=true\n"
    assert_includes stdout, "=== get_stream_error ===\nhas_entity_headers=false:false\nstatus=200\n"
    assert_includes stdout, "body_closed=true\nraised=RuntimeError:stream iteration failed\n"
    assert_includes stdout, "=== get_missing ===\nhas_entity_headers=false:false\nstatus=404\n"
    assert_includes stdout, "=== post_bad_request ===\nhas_entity_headers=true:true\nstatus=400\n"
    assert_includes stdout, "errors=bad_request: empty request body\n"
    assert_includes stdout, "=== get_boom ===\nhas_entity_headers=false:false\nraised=RuntimeError:unhandled app failure\n"
    assert_includes stdout, "env_after script= path=/42/boom logger=Rack::NullLogger\n"
  end

  def test_indus_generated_execution_matches_cruby_oracle_plain_and_gc_stressed
    rack_lib = resolve_pinned_rack_lib!
    expected_out, cruby_err, cruby_status = run_cruby(rack_lib)
    assert cruby_status.success?, "CRuby oracle failed: #{cruby_err}"

    [ {}, { "INDUS_HEAP_MB" => "2" } ].each do |extra_env|
      mode = extra_env.empty? ? "plain" : "INDUS_HEAP_MB=2"
      got_out, got_err, got_status = run_indus(rack_lib, extra_env)

      assert got_status.success?, "Indus (#{mode}) failed (exit #{got_status.exitstatus}): #{got_err}"
      assert_match(/^indus: \d+ bytes, /, got_err, "Expected native execution banner (#{mode})")
      assert_equal expected_out, got_out, "Indus (#{mode}) output diverged from CRuby oracle"
    end
  end

  def test_pinned_rack_blockers_refuse_explicitly_without_fallback
    rack_lib = resolve_pinned_rack_lib!

    blockers = {
      "rack/headers" => /superclass Hash must be defined first for Rack::Headers/,
      "rack/urlmap" => /unknown method quote/,
      "rack/query_parser" => /autoload IPSocket \("socket"\): delayed or conditional autoload trigger requires runtime thunk|unsupported in class body URI::RFC2396_Parser/,
    }

    blockers.each do |feature, expected_error|
      _, stderr, status = run_indus_check(rack_lib, "require #{feature.inspect}\n")
      refute status.success?, "Expected #{feature} to refuse cleanly, but it exited 0"
      assert_match expected_error, stderr
    end
  end

  private
    def resolve_pinned_rack_lib!
      candidates = []
      candidates << ENV["RACK_3_2_7_LIB"] if ENV["RACK_3_2_7_LIB"] && !ENV["RACK_3_2_7_LIB"].empty?
      candidates << File.join(Dir.home, ".gem/ruby/4.0.0/gems/rack-#{PINNED_RACK_VERSION}/lib")
      Gem.path.each do |gem_dir|
        candidates << File.join(gem_dir, "gems/rack-#{PINNED_RACK_VERSION}/lib")
      end

      rack_lib = candidates.uniq.find { |dir| File.file?(File.join(dir, "rack/version.rb")) }
      assert rack_lib, "Pinned rack-#{PINNED_RACK_VERSION} lib not found (set RACK_3_2_7_LIB)"

      version_src = File.read(File.join(rack_lib, "rack/version.rb"))
      assert_includes(
        version_src,
        "VERSION = #{PINNED_RACK_VERSION.inspect}",
        "Refusing to substitute non-#{PINNED_RACK_VERSION} Rack source at #{rack_lib}",
      )
      rack_lib
    end

    def run_cruby(rack_lib)
      Open3.capture3(RbConfig.ruby, "--disable-gems", "-I#{rack_lib}", PROGRAM)
    end

    def run_indus(rack_lib, extra_env)
      env = indus_env(rack_lib).merge(extra_env)
      Open3.capture3(env, RbConfig.ruby, INDUS_BIN, PROGRAM)
    end

    def run_indus_check(rack_lib, inline_code)
      Open3.capture3(indus_env(rack_lib), RbConfig.ruby, INDUS_BIN, "-e", inline_code, "--check")
    end

    def indus_env(rack_lib)
      existing = ENV["INDUS_LOAD_PATH"].to_s
      load_path = existing.empty? ? rack_lib : "#{rack_lib}:#{existing}"
      { "INDUS_LOAD_PATH" => load_path }
    end
end
