require_relative "../../lib/indus/ir"
require_relative "../../lib/indus/types"

types = Indus::Types
function = Indus::Func.new(:thread_value_test, 0)
receiver = Indus::Inst.new(:call)
receiver.ty = :nil
call = Indus::Inst.new(:mcall, [:value, receiver])
types.instance_variable_set(:@classes, {})
types.instance_variable_set(:@settled, false)
types.bind(function, call)
abort "provisional value call was erased" unless call.op == :mcall

# The same receiver becomes an ordinary Thread with a value method.
thread = Indus::Klass.new(:Thread)
value = Indus::Func.new(:"Thread#value", 1)
thread.methods[:value] = value
types.instance_variable_set(:@classes, { Thread: thread })
receiver.ty = :Thread
types.bind(function, call)
abort "Thread value did not bind" unless call.op == :call && call.args.first.equal?(value)

# Eager Thread lowering still represents the handle as the completed value.
receiver = Indus::Inst.new(:call)
receiver.ty = :int
call = Indus::Inst.new(:mcall, [:value, receiver])
types.instance_variable_set(:@settled, true)
types.instance_variable_set(:@discovery_epoch, 1)
types.instance_variable_set(:@settled_epoch, 1)
types.bind(function, call)
abort "eager value identity lost" unless call.op == :nop && call.args == [receiver] && call.ty == :int
abort "missing type assumption" unless call.assumed == [receiver, [:exact, :int]]
puts "thread value readiness: 4 checks passed"
