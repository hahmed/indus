s = "abc"
p s.sub!("b", "b")
p s.gsub!("a", "a")
p s.sub!("z", "z")
p s.gsub!("z", "z")
p s
s = "aaa"
r = s.gsub!("a", "a")
p r
p r.equal?(s)
r = s.sub!("a", "A")
p r
p r.equal?(s)
p "".sub!("", "")
p "".gsub!("", "")
