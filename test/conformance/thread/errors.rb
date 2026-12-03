failed = Thread.new do
  begin
    raise ArgumentError, "thread failure"
  ensure
    puts "ensure"
  end
end
begin
  failed.join
rescue ArgumentError => error
  puts error.message
end
begin
  failed.value
rescue ArgumentError => error
  puts error.message
end
self_joiner = Thread.new do
  begin
    Thread.current.join
  rescue ThreadError
    puts "self join refused"
  end
  9
end
p self_joiner.value
