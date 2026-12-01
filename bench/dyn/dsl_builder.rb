# an instance_eval builder DSL (configuration blocks, route/HTML builders)
class Builder
  def initialize = @parts = []
  def tag(name, text) = @parts << "<#{name}>#{text}</#{name}>"
  def result = @parts.join
  def self.build(&blk) = new.tap { |b| b.instance_eval(&blk) }
end
len = 0
i = 0
while i < 200_000
  html = Builder.build do
    tag :h1, "Title"
    tag :p, "Body"
    tag :em, "x"
  end
  len += html.result.size
  i += 1
end
puts len
