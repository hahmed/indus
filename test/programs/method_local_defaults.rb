def before_assignment
  begin
    raise "early"
    value = 42
  rescue RuntimeError
    puts value.nil?
  end
end

def conditional_assignment(assign)
  value = 42 if assign
  puts value.nil?
  puts value if value
end

before_assignment
conditional_assignment(false)
conditional_assignment(true)
