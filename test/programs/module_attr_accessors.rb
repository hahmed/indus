module BufferingLike
  attr_accessor :sync
  attr_reader :readonly_val
  attr_writer :write_only

  def peek_write_only = @write_only
end

module TransitiveOuter
  include BufferingLike
end

module OrderAfter
  attr_reader :x
  def x = :def_after_wins
end

module OrderBefore
  def x = :def_before_overridden
  attr_reader :x
end

module ReopenedMod
  attr_reader :r
end

module ReopenedMod
  def r = :reopened_def_wins
end

class Socket
  include TransitiveOuter
  include OrderAfter
  include ReopenedMod

  def initialize(ro, xval)
    @readonly_val = ro
    @x = xval
  end

  def sync
    [:socket, super]
  end
end

class BeforeHost
  include OrderBefore
  def initialize(xval) = @x = xval
end

module PrepAttr
  attr_reader :p
end

class PrepHost
  prepend PrepAttr
  def initialize(v) = @p = v
  def p = :shadowed_by_prepend
end

class UnsetReader
  include BufferingLike
end

s = Socket.new(:ro, :xv)
p [:before_write, s.sync, s.readonly_val, s.peek_write_only]
s.sync = true
s.write_only = 42
p [:after_write, s.sync, s.peek_write_only, s.x, s.r]
p [:before_host, BeforeHost.new(:from_ivar).x]
p [:prep_host, PrepHost.new(:from_prep).p]
module AliasMod
  def foo = 1
  def bar = 2
  alias bar foo
end

class AliasHost
  include AliasMod
end

module CondAttr
  attr_accessor :cx
end

class CondInit
  include CondAttr
  def initialize(flag)
    @cx = 7 if flag
  end
end

module AliasAttr
  attr_accessor :ax
  alias old_ax ax
  def ax = 123
end

class AliasAttrHost
  include AliasAttr
end

class SubUnset < UnsetReader
end

u = UnsetReader.new
p [:unset, u.sync, u.readonly_val]
u.sync = true
p [:after_unset_write, u.sync, AliasHost.new.bar]
su = SubUnset.new
p [:sub_unset, su.sync]
su.sync = true
p [:sub_set, su.sync]
p [:cond_init, CondInit.new(false).cx, CondInit.new(true).cx]
a1 = AliasAttrHost.new
a2 = AliasAttrHost.new
a2.ax = 9
p [:alias_attr, a1.old_ax, a1.ax, a2.old_ax]
