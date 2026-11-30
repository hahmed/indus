p [1, 2, 3].fetch(5) { |i| i * 2 }
p [1, 2, 3].fetch(-4) { |i| i }
p [1, 2, 3].fetch(-1) { |i| raise "unused" }
