text = <<~TEXT
require "this_is_text_not_a_library"
require_relative "also_not_a_library"
TEXT
puts text
puts "require 'still_only_text'"
