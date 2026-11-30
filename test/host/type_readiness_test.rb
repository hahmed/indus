require_relative "../../lib/indus/ir"
require_relative "../../lib/indus/types"

types = Indus::Types
function = Indus::Func.new(:readiness_test, 1)
checks = 0
check = ->(condition) { checks += 1; abort "readiness check #{checks} failed" unless condition }

types.instance_variable_set(:@settled, false)
%i[const fconst sconst sconst_ro itof].each do |op|
  value = Indus::Inst.new(op)
  value.ty = op == :fconst || op == :itof ? :float : :int
  check.call(!types.provisional?(function, value))
end

%i[call fld_get gget aget hget hval_at apop phi nop].each do |op|
  value = Indus::Inst.new(op)
  value.ty = :float
  check.call(types.provisional?(function, value))
  value.ty = :dyn
  check.call(!types.provisional?(function, value))
  value.ty = nil
  check.call(types.provisional?(function, value))
end

parameter = function.params.first
function.ptypes = [:float]
check.call(types.provisional?(function, parameter))
types.instance_variable_set(:@settled, true)
check.call(!types.provisional?(function, parameter))
function.ptypes = [nil]
check.call(types.provisional?(function, parameter))

value = Indus::Inst.new(:aget)
value.ty = [:arr, [:poly, [:First]]]
rewrite = Indus::Inst.new(:inspect_v, [value])
types.assume_type(function, rewrite, value)
value.ty[1][1] << :Second
check.call(rewrite.assumed == [value, [:exact, [:arr, [:poly, [:First]]]]])

function.ptypes = [:float]
types.instance_variable_set(:@discovery_epoch, 3)
types.instance_variable_set(:@settled_epoch, 3)
types.instance_variable_set(:@settled, true)
check.call(!types.provisional?(function, parameter))
types.invalidate_settlement!
check.call(types.instance_variable_get(:@discovery_epoch) == 4)
check.call(types.instance_variable_get(:@settled) == false)
check.call(types.instance_variable_get(:@settled_epoch).nil?)
check.call(types.provisional?(function, parameter))
# A stale settled flag cannot certify a newer discovered graph.
types.instance_variable_set(:@settled, true)
types.instance_variable_set(:@settled_epoch, 3)
check.call(types.provisional?(function, parameter))
types.instance_variable_set(:@settled_epoch, 4)
check.call(!types.provisional?(function, parameter))

types.instance_variable_set(:@settled, false)
puts "type readiness: #{checks} checks passed"
