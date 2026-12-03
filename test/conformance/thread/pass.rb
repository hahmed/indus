main = Thread.current
worker = nil
worker = Thread.new do
  p Thread.current.equal?(worker)
  Thread.pass
  p Thread.current.equal?(worker)
  nil
end
worker.join
p Thread.current.equal?(main)
p Thread.pass
