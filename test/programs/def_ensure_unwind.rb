def basic_unwind(log)
  orig = "saved"
  log << "body:#{orig}"
  raise "boom1"
ensure
  log << "ensure:#{orig.inspect}"
end

def nested_unwind(log)
  outer = "O1"
  begin
    inner = "I1"
    log << "nested_body:#{outer}:#{inner}"
    raise ArgumentError, "boom2"
  ensure
    log << "inner_ensure:#{outer.inspect}:#{inner.inspect}"
  end
ensure
  log << "outer_ensure:#{outer.inspect}"
end

def handled_unwind(log)
  state = "init"
  state = "before_raise"
  raise "boom3"
rescue RuntimeError => e
  log << "rescued:#{e.message}:#{state.inspect}"
  state = "after_rescue"
  "recovered"
ensure
  log << "handled_ensure:#{state.inspect}"
end

def return_from_ensure(log)
  value = "val"
  raise "suppressed"
ensure
  log << "ret_ensure:#{value.inspect}"
  return "from_ensure:#{value}"
end

def early_return_with_ensure(log)
  value = "early"
  return "returned:#{value}" if value == "early"
  "unreachable"
ensure
  log << "early_ensure:#{value.inspect}"
  value = "mutated_in_ensure"
end

def nested_return_in_ensure(log)
  a = "A"
  begin
    b = "B"
    return "from_body:#{a}:#{b}"
  ensure
    log << "inner:#{a}:#{b}"
    return "from_inner:#{a}:#{b}"
  end
ensure
  log << "outer:#{a}"
end

def raise_in_rescue_with_ensure(log)
  state = "open"
  raise "first"
rescue RuntimeError => e
  state = "retrying"
  log << "rescue:#{e.message}:#{state}"
  raise ArgumentError, "second"
ensure
  log << "cleanup:#{state}"
end

def cross_call_nested(log)
  tx = "tx1"
  basic_unwind(log)
ensure
  log << "outer_tx:#{tx}"
end

log = []
begin
  basic_unwind(log)
rescue => e
  log << "caught1:#{e.class}:#{e.message}"
end
puts "C1: " + log.join(" | ")

log = []
begin
  nested_unwind(log)
rescue => e
  log << "caught2:#{e.class}:#{e.message}"
end
puts "C2: " + log.join(" | ")

log = []
r3 = handled_unwind(log)
puts "C3: ret=#{r3} | " + log.join(" | ")

log = []
r4 = return_from_ensure(log)
puts "C4: ret=#{r4} | " + log.join(" | ")

log = []
r5 = early_return_with_ensure(log)
puts "C5: ret=#{r5} | " + log.join(" | ")
begin
  raise "after_c5"
rescue => e
  puts "C5_post_raise: #{e.message}"
end

log = []
r6 = nested_return_in_ensure(log)
puts "C6: ret=#{r6} | " + log.join(" | ")

log = []
begin
  raise_in_rescue_with_ensure(log)
rescue => e
  log << "caught7:#{e.class}:#{e.message}"
end
puts "C7: " + log.join(" | ")

log = []
begin
  cross_call_nested(log)
rescue => e
  log << "caught8:#{e.class}:#{e.message}"
end
puts "C8: " + log.join(" | ")
