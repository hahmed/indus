require "minitest/autorun"
require "open3"
require "tmpdir"

class BootstrapConstSetTest < Minitest::Test
  def test_unsupported_registration_refuses_without_executing_argument_effects
    cases = {
      "class C; const_set(:VALUE, puts('effect')); end" => /not a compile-time value/,
      "class C; const_set(:lowercase, 1); end" => /ASCII constant name/,
      "class C; const_set(:VALUE, 1); const_set(:VALUE, 2); end" => /cannot redefine/,
      "class C; VALUE = 1; const_set(:VALUE, 2); end" => /cannot redefine/,
      "class C; const_set(:VALUE, 1); VALUE = 2; end" => /cannot redefine/,
      "class C; const_set(:VALUE, []); end" => /literal scalar/,
      "class C; const_set(:String, 1); end" => /shadow class or module/,
      "module A; class C; const_set(:VALUE, 1); end; end; module B; class C; end; end" => /colliding namespace/,
      "class C; const_set(:VALUE, 1) {}; end" => /two literal arguments/,
      "class C; def self.const_set(a, b); 0; end; const_set(:VALUE, 1); end" => /constant hooks/,
      "class C; def self.const_added(name); puts name; end; const_set(:VALUE, 1); end" => /constant hooks/,
      "class C; freeze; const_set(:VALUE, 1); end" => /freezing/,
      "class Array; def each; puts 'override'; end; end; class C; [:VALUE].each { |name| const_set(name, 1) }; end" => /Array mutation/,
      "class C; [:VALUE].each { |name, extra| const_set(name, 1) }; end" => /one plain block parameter/,
    }
    root = File.expand_path("../..", __dir__)
    Dir.mktmpdir("bootstrap-constants") do |directory|
      cases.each_with_index do |(source, diagnostic), index|
        path = File.join(directory, "#{index}.rb")
        File.write(path, source)
        output, error, status = Open3.capture3("timeout", "-k", "2", "15", File.join(root, "bin/indus"), path)
        assert_equal 1, status.exitstatus, "#{source}\n#{error}"
        assert_empty output
        assert_match diagnostic, error
      end
    end
  end
end
