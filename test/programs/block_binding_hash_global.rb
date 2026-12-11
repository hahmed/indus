$binding_pairs = { beta: 2, alpha: 1 }.freeze
h = $binding_pairs
p $binding_pairs.flat_map { |entry| [entry] }
p $binding_pairs.flat_map { |key,| [key] }
p $binding_pairs.flat_map { |key, value| [key, value] }
p $binding_pairs.map { |entry| entry }
p $binding_pairs.map { |key,| key }
p $binding_pairs.map { |key, value| [key, value] }
$binding_pairs.each { |entry| p entry }
$binding_pairs.each { |key,| p key }
$binding_pairs.each { |key, value| p [key, value] }
p $binding_pairs.flat_map { |key,| ["#{key}"] }
