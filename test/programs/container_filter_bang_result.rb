a = [1, 2, 3]
p a.select! { |x| x > 0 }
p a.reject! { |x| x > 5 }
p a.select! { |x| x > 1 }
p a
p a.keep_if { |x| x > 0 }
p a.reject! { |x| x == 3 }
p a
h = {a: 1, b: 2}
p h.reject! { |k, v| v == 99 }
p h.select! { |k, v| v > 0 }
p h.reject! { |k, v| v == 2 }
p h
p h.keep_if { |k, v| v > 0 }
