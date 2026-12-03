value = nil
fiber = Fiber.new { value }
value = "ready"
puts fiber.resume

def produce
  "result"
end

def consume
  produce
end

produce
puts consume

object = nil
identity = Fiber.new { object.equal?(fiber) }
object = fiber
puts identity.resume
