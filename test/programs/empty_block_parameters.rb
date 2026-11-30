def give
  yield 1, 2
end
puts give { || 7 }
puts give { 8 }
puts [1, 2].map { || 9 }.join(",")
count = 0
2.times { || count += 1 }
puts count
