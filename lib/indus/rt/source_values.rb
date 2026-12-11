# Boundary metadata for permanently rooted source-initialization values.
# Payloads remain ordinary Strings/Arrays, not wrapper classes or object headers.
# Bounded strong retention is ONLY for VM-lifetime source initializer constants.
# Every reference uses the existing precise collector; no raw addresses persist.
class IndusSourceValue
  attr_reader :string, :array, :encoding
  attr_accessor :frozen_value

  def initialize(string, array, encoding)
    @string = string
    @array = array
    @encoding = encoding
    @frozen_value = false
  end
end

# The address argument is ephemeral: this query allocates nothing.
def __source_value_find(handle)
  table = $__indus_source_values
  return nil if table.nil?
  index = 0
  while index < $__indus_source_value_count
    entry = table[index]
    unless entry.string.nil?
      return entry if __handle(entry.string) == handle
    end
    unless entry.array.nil?
      return entry if __handle(entry.array) == handle
    end
    index += 1
  end
  nil
end

def __source_value_publish(entry)
  if $__indus_source_values.nil?
    $__indus_source_values = []
    $__indus_source_value_count = 0
  end
  index = $__indus_source_value_count
  raise RangeError, "permanent source value limit" if index >= 128
  table = $__indus_source_values
  table[index] = entry
  $__indus_source_values = table # publish the possibly grown handle; no retained table aliases
  $__indus_source_value_count = index + 1
  nil
end

def __source_usascii_string(bytes)
  index = 0
  while index < bytes.bytesize
    raise ArgumentError, "US-ASCII source bytes required" if bytes.getbyte(index) >= 128
    index += 1
  end
  value = bytes.dup
  __source_value_publish(IndusSourceValue.new(value, nil, 1))
  value
end

def __source_permanent_freeze_string(value)
  entry = __source_value_find(__handle(value))
  raise TypeError, "source String constructor required" if entry.nil?
  entry.frozen_value = true
  value
end

def __source_permanent_freeze_array(value)
  entry = __source_value_find(__handle(value))
  if entry.nil?
    entry = IndusSourceValue.new(nil, value, 0)
    __source_value_publish(entry)
  end
  entry.frozen_value = true
  value
end

def __source_value_frozen(handle)
  entry = __source_value_find(handle)
  !entry.nil? && entry.frozen_value
end

def __source_value_encoding(handle)
  entry = __source_value_find(handle)
  entry.nil? || entry.encoding == 0 ? "UTF-8" : "US-ASCII"
end

# Actual encoding belongs to the registered value, not its source spelling.
def __source_str_encoding(value) = Encoding.new(__source_value_encoding(__handle(value)))

def __source_value_guard(handle)
  raise FrozenError, "can't modify frozen source value" if __source_value_frozen(handle)
  nil
end
