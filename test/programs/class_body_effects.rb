class BodyEffectLog
  def self.record(value)
    puts value
  end
end

BodyEffectLog.record("before")
class OrderedBodyEffects
  VALUES = []
  BodyEffectLog.record("enter")
  VALUES << 10
  if VALUES.length == 1
    VALUES << 20
    BodyEffectLog.record("inside")
  end
  unless VALUES.empty?
    VALUES << 30
  end
  BodyEffectLog.record(VALUES.length)
end
BodyEffectLog.record("after")
p OrderedBodyEffects::VALUES
