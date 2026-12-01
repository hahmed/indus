require "thread"
worker = Thread.new(21) { |n| n * 2 }
puts worker.value
