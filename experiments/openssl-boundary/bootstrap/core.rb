# Explicitly unavailable core operations reached by native-library wrappers.
# These are operation refusals, not replacement descriptor or warning behaviour.
class IO
  def self.pipe(*arguments)
    __native_unavailable("IO.pipe")
  end
end

def warn(*arguments, **options)
  __compiler_unavailable("Kernel#warn: warning policy and stderr formatting unsupported at this boundary")
end
