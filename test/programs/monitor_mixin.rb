require "monitor"

class GuardedBox
  include MonitorMixin
  def value
    synchronize { 42 }
  end
end
box = GuardedBox.new
p box.value
p box.mon_locked?
p box.mon_try_enter
p box.mon_owned?
box.mon_exit
p box.mon_locked?

class ExplicitBox
  include MonitorMixin
  def initialize(value)
    mon_initialize
    @value = value
  end
  def value
    mon_synchronize { @value }
  end
  def initialize_again
    mon_initialize
  end
end
explicit = ExplicitBox.new("value")
p explicit.value
begin
  explicit.initialize_again
rescue ThreadError => error
  puts error.message
end
p explicit.mon_locked?
