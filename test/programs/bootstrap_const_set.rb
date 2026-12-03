class BootstrapValues
  const_set(:ANSWER, 42)
  self.const_set("LABEL", "value")
  const_set(:NOTHING, nil)
  const_set(:DISABLED, false)
  const_set(:TOKEN, :ready)
  %w[FIRST SECOND].each do |name|
    const_set(name, name)
    const_set("#{name}_ENABLED", true)
  end
  def answer
    ANSWER
  end
end
module BootstrapNamespace
  const_set(:VALUE, 7)
end
class BootstrapChild < BootstrapValues
end
puts BootstrapValues::ANSWER
puts BootstrapValues::LABEL
p BootstrapValues::NOTHING
p BootstrapValues::DISABLED
p BootstrapValues::TOKEN
puts BootstrapValues::FIRST
puts BootstrapValues::SECOND
p BootstrapValues::FIRST_ENABLED
p BootstrapValues::SECOND_ENABLED
puts BootstrapNamespace::VALUE
puts BootstrapChild::ANSWER
puts BootstrapChild.new.answer
p BootstrapValues.const_defined?(:ANSWER)
p BootstrapValues.constants.sort
