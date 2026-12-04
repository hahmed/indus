require "minitest/autorun"
require "open3"
require "tmpdir"

class DeprecationsTest < Minitest::Test
  def test_observable_or_unproven_deprecation_refuses
    base = "class Holder\nclass Old; end\nclass Current; end\ndeprecate_constant :Old\nend\n"
    sources = [
      base + "puts Holder::Old.name",
      base + "puts Holder.const_get(:Old).name",
      base + "name = :Old; puts Holder.const_get(name).name",
      base + "def later; Holder::Old.new; end; later",
      base + "class Holder::Old; end",
      base + "class Holder::Old::Child; end",
      base + "Holder.send(:const_get, :Old)",
      base.sub("deprecate_constant :Old", "def self.deprecate_constant(name); puts 'hook'; end\ndeprecate_constant :Old"),
      base.sub("deprecate_constant :Old", "deprecate_constant :Missing"),
      base.sub("deprecate_constant :Old", "deprecate_constant(:Old) { puts 'effect' }"),
      base + "Holder.instance_eval { const_get(:Old) }",
      base + "AliasHolder = Holder; puts AliasHolder::Old.name",
      base + "AliasHolder = Holder; class AliasHolder::Old; end",
      base + "obj = Holder.new; puts obj.class::Old.name",
      "class Holder; Value = 1; Value = 2; deprecate_constant :Value; end",
      base.sub("class Old; end", "def self.const_added(name); puts 'hook'; end\nclass Old; end")
    ]
    root = File.expand_path("../..", __dir__)
    Dir.mktmpdir("deprecation-refusals") do |directory|
      sources.each_with_index do |source, index|
        path = File.join(directory, "#{index}.rb")
        File.write(path, source)
        stdout, stderr, status = Open3.capture3("timeout", "-k", "2", "15", File.join(root, "bin/indus"), path)
        assert_equal 1, status.exitstatus, stderr
        assert_empty stdout
        assert_match(/deprecat/, stderr)
      end
    end
  end
end
