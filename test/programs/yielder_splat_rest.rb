class Runner
  def run(*args)
    args << 100
    total = 0
    i = 0
    while i < args.size
      total += args[i]
      i += 1
    end
    yield total if block_given?
    total
  end

  def forward(*args)
    run(*args)
  end

  def forward_multi(a, b)
    run(1, *a, 2, *b, 3)
  end

  def forward_single_copy(a)
    run(*a)
  end
end

r = Runner.new
puts r.forward(10, 20, 12)
puts r.run(3, 4) { |x| puts "yielded=" + x.to_s }

xs = [4, 5]
ys = [6, 7]
puts r.forward_multi(xs, ys)
puts "xs_after_multi=" + xs.size.to_s + " ys_after_multi=" + ys.size.to_s

zs = [8, 9]
puts r.forward_single_copy(zs)
puts "zs_after_copy=" + zs.size.to_s
