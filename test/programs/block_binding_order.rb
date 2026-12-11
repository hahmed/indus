def binding_receiver
  puts "receiver"
  { beta: 2, alpha: 1 }.freeze
end
p binding_receiver.flat_map { |key,|
  puts "visit #{key}"
  ["#{key}:first", "#{key}:second"]
}
h = { beta: 2, alpha: 1 }
p h.each { |key,| puts key }.equal?(h)
