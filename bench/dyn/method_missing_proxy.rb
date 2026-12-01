# a method_missing proxy in front of a real object (delegators, decorators, mocks)
class Account
  attr_accessor :balance
  def initialize = @balance = 0
  def deposit(n) = @balance += n
  def withdraw(n) = @balance -= n
end
class Logged
  def initialize(t) = (@t = t; @n = 0)
  def calls = @n
  def method_missing(name, *args)
    @n += 1
    @t.send(name, *args)
  end
  def respond_to_missing?(name, priv = false) = @t.respond_to?(name, priv)
end
a = Logged.new(Account.new)
i = 0
while i < 1_000_000
  a.deposit(3)
  a.withdraw(1)
  i += 1
end
puts a.calls, a.balance
