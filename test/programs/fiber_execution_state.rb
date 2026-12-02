class Fiber
  attr_accessor :active_support_execution_state
end
root = Fiber.current
root.active_support_execution_state = { user: "root" }
child = Fiber.new do
  puts Fiber.current.active_support_execution_state.nil?
  Fiber.current.active_support_execution_state = { user: "child" }
  Fiber.yield Fiber.current.active_support_execution_state[:user]
  puts Fiber.current.active_support_execution_state[:user]
end
puts child.resume
puts root.active_support_execution_state[:user]
child.resume
puts root.active_support_execution_state[:user]
