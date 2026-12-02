def echo_bool
  p true
end
def echo_string
  p "string"
end
def echo_number
  p 123
end
p echo_bool
p echo_string
p echo_number
p(p nil)
fiber = Fiber.new { p false }
p fiber.resume
