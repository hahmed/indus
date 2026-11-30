p(())
p([(), 1])
p(() && 7)
p(() || 7)
p(if (); 1; else; 2; end)
p(unless (); 3; else; 4; end)
x = ()
p(x.nil?)
def empty_value
  ()
end
p(empty_value)
