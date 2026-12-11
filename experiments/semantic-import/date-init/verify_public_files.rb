# Verify the selective source-only delivery, never glob experimental artifacts.
require "json"
require "digest"
root = File.expand_path("../../..", __dir__)
manifest = JSON.parse(File.read(File.join(__dir__, "PUBLIC-FILES.json")))
manifest.fetch("files").each do |relative, info|
  raise "nonrelative delivery path" if relative.start_with?("/", "~") || relative.split("/").include?("..")
  raise "generated/binary delivery path" if relative.match?(%r{(?:\A|/)(?:artifacts|build|\.git)(?:/|\z)|\.(?:dylib|bundle|so|o|bin|log)\z})
  path = File.join(root, relative)
  raise "delivery source changed: #{relative}" unless Digest::SHA256.file(path).hexdigest == info.fetch("sha256")
  raise "delivery size changed" unless File.size(path) == info.fetch("bytes")
  text = File.read(path)
  forbidden = [["", "Users", ""].join("/"), ["", "nix", "store", ""].join("/"), ["native", "parallel"].join("-") + "/"]
  raise "local/private context in delivery" if forbidden.any? { text.include?(_1) }
end
puts "verified #{manifest.fetch('files').size} selective source/test/vendor files; no generated artifacts"
