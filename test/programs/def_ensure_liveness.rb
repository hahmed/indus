def read_before_assign(log)
  raise "early"
  late = "never_reached"
  num = 42
ensure
  log << "late_nil=#{late.nil?} num_nil=#{num.nil?}"
end

def read_after_begin(log)
  begin
    val = 10
    raise "e"
  rescue
    log << "rescued"
  end
  log << "after=#{val}"
end

def nested_outer_handler(log)
  begin
    inner_val = "from_inner"
    raise "boom"
  ensure
    log << "inner_fin"
  end
ensure
  log << "outer_saw=#{inner_val.inspect}"
end

def compound_writes_and_reads(log)
  n = 1
  s = nil
  t = "init"
  begin
    n += 4
    s ||= "filled"
    t &&= "updated"
    a, b = "left", "right"
    raise "err"
  ensure
    n += 10
    s ||= "fallback"
    t &&= "#{t}!"
    log << "n=#{n} s=#{s} t=#{t} a=#{a} b=#{b}"
  end
end

def closure_with_ensure(log)
  acc = 0
  bump = ->(d) { acc += d }
  begin
    bump.call(3)
    acc += 4
    raise "stop"
  ensure
    log << "acc=#{acc}"
  end
end

def body_local_int_stays_unboxed(log)
  total = 0
  begin
    i = 0
    while i < 5
      total += i
      i += 1
    end
  ensure
    log << "total=#{total}"
  end
end

log = []
begin
  read_before_assign(log)
rescue => e
  log << "caught:#{e.message}"
end
puts "L1: " + log.join(" | ")

log = []
read_after_begin(log)
puts "L2: " + log.join(" | ")

log = []
begin
  nested_outer_handler(log)
rescue => e
  log << "caught:#{e.message}"
end
puts "L3: " + log.join(" | ")

log = []
begin
  compound_writes_and_reads(log)
rescue => e
  log << "caught:#{e.message}"
end
puts "L4: " + log.join(" | ")

log = []
begin
  closure_with_ensure(log)
rescue => e
  log << "caught:#{e.message}"
end
puts "L5: " + log.join(" | ")

log = []
body_local_int_stays_unboxed(log)
puts "L6: " + log.join(" | ")
