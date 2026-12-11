# io/nonblock 0.3.2 adds these public operations to IO, with no load-time
# descriptor mutation. Refuse operations until descriptor ownership, restoration
# across block exceptions, and scheduler behaviour are supported at this boundary.
class IO
  def nonblock?
    __native_unavailable("IO#nonblock?")
  end

  def nonblock=(value)
    __native_unavailable("IO#nonblock=")
  end

  def nonblock(*arguments)
    __native_unavailable("IO#nonblock")
  end
end
