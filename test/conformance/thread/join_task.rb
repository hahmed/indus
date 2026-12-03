target = Thread.new do
  Thread.pass
  "completed"
end
joiner = nil
joiner = Thread.new do
  p target.join.equal?(target)
  p target.value
  p Thread.current.equal?(joiner)
  7
end
p joiner.value
p target.value
