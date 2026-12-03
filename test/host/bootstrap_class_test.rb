require "minitest/autorun"
require "open3"
require "tmpdir"

class BootstrapClassTest < Minitest::Test
  def test_unproven_class_elaboration_refuses
    prefix = "class Family; end\n"
    family = <<~RUBY
      %w[Child].each do |name|
        generated = Class.new(Family) {}
        Family.const_set(name, generated)
      end
    RUBY
    cases = [
      [prefix + "Family.constants\n" + family, /reflection before/],
      [prefix + "p Family::Child\n" + family, /before registration/],
      [prefix + "p Object.const_get('Family::Child')\n" + family, /before registration/],
      [prefix + family + "p Family.const_get(:Child, puts('effect'))", /one literal argument/],
      [prefix + family + "p defined?(Family.const_get(:Child))", /defined\? lookup/],
      ["class Family; Child = 1; end\n" + family, /defined elsewhere/],
      [prefix + "class Family::Child; end\n" + family, /duplicate class-family/],
      ["class Family; def self.inherited(child); puts 'hook'; end; end\n" + family, /mutation hooks/],
      [prefix + "Family.freeze\n" + family, /freezing/],
      ["class Integer; end\n" + prefix + family.sub("Class.new(Family)", "Class.new(Integer)"), /native value superclasses/],
      [prefix + family.sub("%w[Child]", "[:Child]").sub("const_set(name,", "const_set(name.tr('-', '_'),"), /tr needs literal Strings/],
      [prefix + "Family = 1\n" + family, /defined elsewhere|replaces a class/],
      [prefix + "class << Family; def new; nil; end; end\n" + family, /external singleton/],
      [prefix + "def Class.new(*args); 0; end\n" + family, /core class methods/],
      [prefix + "String.prepend(Module.new {})\n" + family, /core class mutation/],
      [prefix + family.sub("Family.const_set", "Object.const_set"), /declared namespace|nested namespace/],
      [prefix + "generated = nil\n" + family, /overwrite an outer local/],
      [prefix + family.sub("Class.new(Family) {}", "Class.new(Family) { define_method(:value) { super } }"), /implicit super/],
      [prefix + family.sub("Class.new(Family) {}", "Class.new(Family) { puts 'effect' }"), /only define_method/],
      [prefix + family.sub("Class.new(Family) {}", "Class.new(Family) { define_method(:value) { name += 'changed' } }"), /captured variable mutation/],
      [prefix + family.sub("Class.new(Family) {}", "Class.new(Family) { define_method(:value) { Family } }"), /lexical constants/],
      [prefix + family.sub("Class.new(Family) {}", "Class.new(Family) { define_method(:value) { def nested; 1; end } }"), /nested class-family/],
    ]
    root = File.expand_path("../..", __dir__)
    Dir.mktmpdir("bootstrap-classes") do |directory|
      cases.each_with_index do |(source, diagnostic), index|
        path = File.join(directory, "#{index}.rb")
        File.write(path, source)
        stdout, stderr, status = Open3.capture3("timeout", "-k", "2", "15", File.join(root, "bin/indus"), path)
        assert_equal 1, status.exitstatus, "#{source}\n#{stderr}"
        assert_empty stdout
        assert_match diagnostic, stderr
      end
    end
  end
end
