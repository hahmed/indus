require "minitest/autorun"
require "open3"
require "tmpdir"

class NamespacesTest < Minitest::Test
  def test_unproven_namespace_bindings_refuse
    sources = [
      "class Target; end\nif false; MissingAlias = Target; end\nputs MissingAlias.name\n",
      "FutureAlias = FutureTarget\nclass FutureTarget; end\nputs FutureAlias.name\n",
      "class Target; end\nputs LaterAlias.name\nLaterAlias = Target\n",
      "class Target; end\nTarget = 1\nputs Target\n",
      "Target = 1\nclass Target; end\n",
      "class Target; end\nmodule Target; end\n",
      "module Target; end\nclass Target; end\n",
      "class Child < FutureParent; end\nclass FutureParent; end\n",
      "class Target < Target; end\n",
      "class Target; end\nFirstAlias = SecondAlias\nSecondAlias = Target\nputs FirstAlias.name\n",
      "module Outer; class Target; def self.name; 'override'; end; end; end\nputs Outer::Target.name\n",
      "module Outer; class Target; class << self; def name; 'override'; end; end; end; end\nputs Outer::Target.name\n"
    ]
    root = File.expand_path("../..", __dir__)
    Dir.mktmpdir("namespace-refusals") do |directory|
      sources.each_with_index do |source, index|
        path = File.join(directory, "#{index}.rb")
        File.write(path, source)
        stdout, stderr, status = Open3.capture3("timeout", "-k", "2", "15", File.join(root, "bin/indus"), path)
        assert_equal 1, status.exitstatus, stderr
        assert_empty stdout
        assert_match(/uninitialized constant|before registration|conditional class alias|replaces|changes class|superclass|intrinsic overrides/, stderr)
      end
    end
  end
end
