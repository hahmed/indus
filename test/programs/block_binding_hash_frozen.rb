h = { beta: 2, alpha: 1 }.freeze
p h.flat_map { |entry| [entry] }
p h.flat_map { |key,| [key] }
p h.flat_map { |key, value| [key, value] }
p h.map { |entry| entry }
p h.map { |key,| key }
p h.map { |key, value| [key, value] }
h.each { |entry| p entry }
h.each { |key,| p key }
h.each { |key, value| p [key, value] }
