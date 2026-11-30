require "tmpdir"
require "fileutils"
require "open3"

Dir.mktmpdir("indus-runner-test") do |dir|
  examples = File.join(dir, "examples")
  FileUtils.mkdir_p(examples)
  expected = { "pass" => "PASS", "fail" => "FAIL", "refuse" => "REJECT", "native" => "ERROR",
               "signal" => "ERROR", "timeout" => "ERROR", "empty" => "ERROR", "skew" => "HARNESS-SKEW" }
  expected.each_key do |name|
    File.write(File.join(examples, "#{name}.rb"), name == "skew" ? "puts 'not a passing example'\n" : "puts 'MSPEC-DONE pass=1 fail=0'\n")
  end
  compiler = File.join(dir, "compiler")
  File.write(compiler, <<~SH)
    #!/bin/bash
    case "$(basename "$1" .rb)" in
      pass) echo 'MSPEC-DONE pass=1 fail=0';;
      fail) echo 'MSPEC-FAIL: wrong output'; echo 'MSPEC-DONE pass=0 fail=1';;
      refuse) echo "lib/indus/types.rb:42:in 'bind': unsupported" >&2; exit 1;;
      native) echo "lib/indus/metal.rb:63:in 'run': native execution failed" >&2; exit 1;;
      signal) echo "lib/indus/types.rb:42:in 'bind': signal" >&2; exit 139;;
      timeout) echo "lib/indus/types.rb:42:in 'bind': timeout" >&2; exit 124;;
      empty) exit 0;;
    esac
  SH
  FileUtils.chmod(0755, compiler)
  results = File.join(dir, "results.tsv")
  runner = File.expand_path("../../tools/rubyspec/run-indus.sh", __dir__)
  output, error, status = Open3.capture3({ "INDUS" => compiler, "RUBYSPEC_JOBS" => "1" }, runner, examples, results)
  abort "runner failed: #{output}\n#{error}" unless status.success?
  got = File.readlines(results).to_h { |line| name, kind = line.split("\t"); [name, kind] }
  abort "classification mismatch: #{got.inspect}" unless got == expected
  puts "ruby/spec runner: #{expected.size} classifications passed"
end
