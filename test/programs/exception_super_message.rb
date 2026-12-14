class CustomError < StandardError
  def initialize(msg, detail = nil)
    super(msg)
    @detail = detail
  end

  def message
    @detail ? [super, @detail].join(": ") : super
  end
end

class SubCustomError < CustomError
end

begin
  raise CustomError.new("failed", "constraint")
rescue CustomError => e
  puts e.message
end

begin
  raise SubCustomError.new("sub-failed", "detail")
rescue CustomError => e
  puts e.message
end

begin
  raise CustomError.new("plain")
rescue CustomError => e
  puts e.message
end
