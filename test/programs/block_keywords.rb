def positional(value)
  yield value
end
def keyed
  yield 7, b: 8
end
def only_keyed
  yield b: 9
end
p positional([1, 2]) { |a, b: :b, c: :c| [a, b, c] }
p positional({b: 2}) { |a, b: 1| [a, b] }
p keyed { |a, b: 1| [a, b] }
p only_keyed { |a, b: 1| [a, b] }
p keyed { |a, b:| [a, b] }
count = 0
p keyed { |a, b: (count += 1)| b }
p count
