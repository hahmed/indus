SPECIAL = '#'
HEX_CHAR = /[0-9a-fA-F]/
HEX_PAIR = /#{HEX_CHAR}#{HEX_CHAR}/
VALUE = /\A (?!["#]) ((?: #{HEX_PAIR} | [a-z] )*) \z/x
HASH_CHARACTER = /[#{SPECIAL}]/
puts HEX_PAIR.source
puts VALUE.source
["", "a", "ab", "A1", "#", '"', "fz", "0a", "\n"].each do |string|
  p VALUE.match?(string)
end
p HASH_CHARACTER.match?("#")
p HASH_CHARACTER.match?("x")
p /(?i:a)(?-i:b)/.match?("Ab")
p /(?i:a)(?-i:b)/.match?("AB")
p /\A(?![^x])/.match?("")
p /\A(?![^x])/.match?("x")
p /\A(?![^x])/.match?("a")
p /a\ b\#c # comment
   d/x.match?("a b#cd")
