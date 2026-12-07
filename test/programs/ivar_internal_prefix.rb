class PrefixFields
  def initialize
    @__context = 11
    @__spare0 = 22
  end
end
p PrefixFields.new.instance_variables.sort

class ReflectivePrefixFields
  def initialize
    @__context = 31
    @__spare0 = 42
  end

  def write(name, value)
    instance_variable_set(name, value)
  end

  def read(name)
    instance_variable_get(name)
  end
end
record = ReflectivePrefixFields.new
p record.instance_variables.sort
record.write(:@fresh, 53)
p record.read(:@__context), record.read(:@__spare0), record.read(:@fresh)
p record.instance_variables.sort
record.write(:@__spare1, 64)
p record.read(:@__spare0), record.read(:@__spare1), record.read(:@fresh)
p record.instance_variables.sort
GC.start
p record.read(:@__context), record.read(:@__spare0), record.read(:@__spare1), record.read(:@fresh)
