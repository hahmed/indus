# Explicit experimental preparation, never called by the application compiler.
require "digest"
require "json"
require "open3"
require "fileutils"

root = File.expand_path("~/.local/share/mise/installs/ruby/4.0.9")
provider = File.realpath(ARGV.fetch(0))
output = File.expand_path(ARGV.fetch(1))
source = File.join(__dir__, "digest_arena.c")
FileUtils.mkdir_p(File.dirname(output))
command = ["clang", "-dynamiclib", "-I#{root}/include", source, provider, "-o", output]
messages, status = Open3.capture2e(*command)
raise messages unless status.success?
manifest = {
  source_sha256: Digest::SHA256.file(source).hexdigest,
  binary_sha256: Digest::SHA256.file(output).hexdigest,
  provider: provider,
  provider_sha256: Digest::SHA256.file(provider).hexdigest,
  headers: %w[opensslv.h evp.h objects.h err.h].to_h { |name| [name, Digest::SHA256.file(File.join(root, "include/openssl", name)).hexdigest] },
  command: command,
}
File.write(output + ".json", JSON.pretty_generate(manifest))
puts output
