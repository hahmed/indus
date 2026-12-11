begin
  raise LoadError, "missing library"
rescue LoadError => error
  puts error.class
  puts error.message
  p error.path
  p error.is_a?(ScriptError)
end
puts LoadError.new.message
p LoadError.new.path
