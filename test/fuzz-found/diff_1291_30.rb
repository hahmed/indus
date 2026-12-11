v0 = nil
v1 = nil
v2 = nil
v3 = nil
v4 = nil
if 7 < 3
  puts [2, -3].inspect
else
  puts "  pad  ".chars.inspect
end
if ("a,b,c" + "ab").chars.empty?
  puts [-1, 3, -3].inspect
else
  puts ["", "a,b,c"].map { |x| x * 2 }.inspect
end
if [3, -1, 49].join("Mixed Case").chars.empty?
  puts ["Mixed Case", "a", "a,b,c"].select { |x| x < -1 }.inspect
else
  puts [-3, 44].inspect
end
