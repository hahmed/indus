# Reference-only dependency evidence. Run with the target application's bundle:
# bundle exec ruby /path/to/trace.rb
# Does not initialize an application or replace any OpenSSL operation.
seen = Hash.new(0)
trace = TracePoint.new(:call, :c_call) do |event|
  owner = event.defined_class.to_s
  if owner.include?("OpenSSL")
    seen[[owner, event.method_id]] += 1
  end
end
trace.enable
require "rails"
trace.disable
puts "Reference Rails #{Rails.version}; #{RUBY_DESCRIPTION}"
puts "OpenSSL gem #{Gem.loaded_specs.fetch('openssl').version}"
puts OpenSSL::OPENSSL_LIBRARY_VERSION
seen.sort_by { |(owner, method), _| [owner, method.to_s] }.each do |(owner, method), count|
  puts "#{owner}##{method}: #{count}"
end
puts "Loaded OpenSSL features:"
$LOADED_FEATURES.grep(%r{/(?:openssl(?:/|\.)|[^/]*openssl)}).each do |path|
  # Report portable feature names, not host installation paths.
  puts path.sub(%r{.*?/lib/}, "lib/").sub(%r{.*?/openssl-\d[^/]*/}, "openssl/") unless path.end_with?(".bundle", ".so")
end
