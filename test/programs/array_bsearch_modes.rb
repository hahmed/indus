a = [0, 1, 2, 3, 4]
p a.bsearch { |x| x >= 2 }
p a.bsearch_index { |x| x >= 2 }
p a.bsearch { |x| x > 9 }
p a.bsearch_index { |x| x > 9 }
p a.bsearch { |x| nil }
p a.bsearch_index { |x| nil }
p a.bsearch { |x| 2 <=> x }
p a.bsearch_index { |x| 2 <=> x }
p a.bsearch { |x| x < 2 ? 1.0 : x > 2 ? -1.0 : 0.0 }
p a.bsearch_index { |x| x < 2 ? 1.0 : x > 2 ? -1.0 : 0.0 }
p a.bsearch { |x| 1 }
p a.bsearch { |x| -1 }
p [].bsearch { |x| true }
p [7].bsearch { |x| true }
p [7].bsearch_index { |x| false }
begin
  a.bsearch { |x| "invalid" }
rescue TypeError
  puts "TypeError"
end
