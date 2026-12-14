def dominating_int_before_begin(flag, fail_now, log)
  raise ArgumentError, "bad" if flag < 0
  buf = 0
  begin
    if flag > 0
      buf = flag * 10
    end
    raise "fail" if fail_now
    buf
  ensure
    log << "buf=#{buf}"
  end
end

def conditional_init_stays_nullable(cond, log)
  if cond
    val = 7
  end
  begin
    raise "err"
  ensure
    log << "val_nil=#{val.nil?} val=#{val}"
  end
end

log = []
r = dominating_int_before_begin(2, false, log)
puts "D1: ret=#{r} | " + log.join(" | ")

log = []
begin
  dominating_int_before_begin(3, true, log)
rescue => e
  log << "caught:#{e.message}"
end
puts "D2: " + log.join(" | ")

log = []
begin
  conditional_init_stays_nullable(false, log)
rescue => e
  log << "caught:#{e.message}"
end
puts "D3: " + log.join(" | ")

# Top-level main shared ||= and &&= before cell exists
begin
  main_or ||= "lazy_or"
  main_and &&= "lazy_and"
  raise "main_err"
rescue => e
  puts "D4: or=#{main_or} and_nil=#{main_and.nil?} err=#{e.message}"
end
