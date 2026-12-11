BINDING_PAIRS = { beta: 2, alpha: 1 }.freeze
h = BINDING_PAIRS
p BINDING_PAIRS.flat_map { |entry| [entry] }
p BINDING_PAIRS.flat_map { |key,| [key] }
p BINDING_PAIRS.flat_map { |key, value| [key, value] }
p BINDING_PAIRS.map { |entry| entry }
p BINDING_PAIRS.map { |key,| key }
p BINDING_PAIRS.map { |key, value| [key, value] }
BINDING_PAIRS.each { |entry| p entry }
BINDING_PAIRS.each { |key,| p key }
BINDING_PAIRS.each { |key, value| p [key, value] }
p BINDING_PAIRS.flat_map { |key,| ["#{key}"] }
