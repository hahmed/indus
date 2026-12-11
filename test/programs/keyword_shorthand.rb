def label
  "method"
end

def show(value:, label:)
  puts value
  puts label
end

value = 42
values = { value:, label: }
puts values[:value]
puts values[:label]
show(value:, label:)
first, = [7, 8, 9]
puts first
