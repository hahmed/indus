require "minitest/autorun"
require "open3"
require "tmpdir"

class BootstrapInterpolationTest < Minitest::Test
  def test_interpolation_does_not_execute_or_coerce_unproven_expressions
    expressions = [":Child", "123", 'puts("effect")', 'name; puts("effect")', 'name.tr("-", "_", &make_proc)']
    root = File.expand_path("../..", __dir__)
    Dir.mktmpdir("bootstrap-interpolation") do |directory|
      expressions.each_with_index do |expression, index|
        source = <<~RUBY
          def make_proc
            puts "effect"
            -> {}
          end
          class Family; end
          %w[Child].each do |name|
            klass = Class.new(Family) {}
        RUBY
        source += 'Family.const_set("X#{' + expression + '}", klass)' + "\nend\n"
        path = File.join(directory, "#{index}.rb")
        File.write(path, source)
        stdout, stderr, status = Open3.capture3("timeout", "-k", "2", "15", File.join(root, "bin/indus"), path)
        assert_equal 1, status.exitstatus, stderr
        assert_empty stdout
        assert_match(/class-family interpolation|class-family name must be literal/, stderr)
      end
    end
  end
end
