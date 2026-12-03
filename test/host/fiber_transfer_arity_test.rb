require "open3"
require "tmpdir"
root = File.expand_path("../..", __dir__)
Dir.chdir(root)
cases = [
  'Fiber.new { Fiber.yield(1, 2) }.resume',
  'Fiber.new { Fiber.yield(puts("first"), puts("second")) }.resume',
  'fiber = Fiber.new { Fiber.yield }; fiber.resume; fiber.resume(1, 2)',
  'def identity(value); value; end; fiber = identity(Fiber.new { Fiber.yield }); fiber.resume; fiber.resume(puts("first"), puts("second"))',
]
Dir.mktmpdir("fiber-arity-") do |directory|
  cases.each_with_index do |body, index|
    path = File.join(directory, "#{index}.rb")
    File.write(path, "require \"fiber\"\n#{body}\n")
    output, error, status = Open3.capture3("timeout", "-k", "2", "30", "bin/indus", path)
    abort "missing explicit refusal: #{body}\n#{output}\n#{error}" unless status.exitstatus == 1 && output.empty? && error.include?("accepts at most one value")
  end
end
puts "fiber transfer arity: #{cases.size} refusals passed"
