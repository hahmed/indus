p ["", "a,b,c"].map { |value| value * 2 }
result = ["", "a,b,c", ""].map { |value| value * 2 }
GC.start
p result
p result[0] == ""
p result[2] == ""
