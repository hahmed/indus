# Literal reducer of concurrent-ruby 1.3.8 utility/processor_counter.rb:1,55.
# CRuby loads the actual Etc extension and reports a positive Integer.
# Indus currently refuses at require expansion; no stub/CPU-count literal.
require 'etc'
count = Etc.nprocessors
raise 'Etc.nprocessors contract' unless count.is_a?(Integer) && count > 0
puts 'Etc.nprocessors: positive Integer'
