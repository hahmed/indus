class DefaultReceiver
  def number(value = 7)
    value
  end
  def nothing(value = nil)
    value
  end
end
class ReceiverHolder
  attr_reader :receiver
  def initialize
    @receiver = DefaultReceiver.new
  end
end
holder = ReceiverHolder.new
p holder.receiver.number
p holder.receiver.nothing
p holder.receiver.number(11)
