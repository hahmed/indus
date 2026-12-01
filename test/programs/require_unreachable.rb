def optional_feature
  require "a_dependency_that_is_not_installed"
  puts "unreachable"
end

puts "no optional dependencies loaded"
