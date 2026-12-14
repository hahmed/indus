def break_in_while_ensure(log)
  i = 0
  while i < 5
    begin
      tag = "w#{i}"
      log << "iter:#{tag}"
      break if i == 1
    ensure
      log << "ensure:#{tag}"
    end
    i += 1
  end
end

def next_in_while_ensure(log)
  i = 0
  while i < 3
    i += 1
    begin
      tag = "n#{i}"
      if i == 2
        log << "skip:#{tag}"
        next
      end
      log << "body:#{tag}"
    ensure
      log << "ensure:#{tag}"
    end
  end
end

def break_and_next_in_each_ensure(log)
  [1, 2, 3, 4].each do |n|
    begin
      tag = "e#{n}"
      if n == 2
        log << "each_next:#{tag}"
        next
      end
      if n == 3
        log << "each_break:#{tag}"
        break
      end
      log << "each_body:#{tag}"
    ensure
      log << "each_ensure:#{tag}"
    end
  end
end

def nested_retry_ensure(log)
  attempts = 0
  begin
    attempts += 1
    step = "try#{attempts}"
    log << "body:#{step}"
    raise "fail_#{attempts}" if attempts < 2
    "ok:#{step}"
  rescue RuntimeError => e
    begin
      inner = "inner#{attempts}"
      log << "rescue:#{e.message}:#{inner}"
      retry
    ensure
      log << "nested_ensure:#{inner}"
    end
  ensure
    log << "outer_ensure:#{step}"
  end
end

def ensure_exception_replaces_original(log)
  outer = "outer_res"
  begin
    inner = "inner_res"
    log << "start:#{inner}"
    raise RuntimeError, "original"
  ensure
    log << "inner_ensure:#{inner}"
    raise ArgumentError, "replacement"
  end
ensure
  log << "outer_ensure:#{outer}"
end

log = []
break_in_while_ensure(log)
begin
  raise "post_break_while"
rescue => e
  log << "after:#{e.message}"
end
puts "A1: " + log.join(" | ")

log = []
next_in_while_ensure(log)
begin
  raise "post_next_while"
rescue => e
  log << "after:#{e.message}"
end
puts "A2: " + log.join(" | ")

log = []
break_and_next_in_each_ensure(log)
begin
  raise "post_each"
rescue => e
  log << "after:#{e.message}"
end
puts "A3: " + log.join(" | ")

log = []
r4 = nested_retry_ensure(log)
puts "A4: ret=#{r4} | " + log.join(" | ")

log = []
begin
  ensure_exception_replaces_original(log)
rescue => e
  log << "caught:#{e.class}:#{e.message}"
end
puts "A5: " + log.join(" | ")
