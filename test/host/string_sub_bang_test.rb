require_relative "../../lib/indus/rt/core"
def __ld8(s, i) = s.getbyte(i)
def __st8(s, i, v) = s.setbyte(i, v)
def __salloc(n) = "\0" * n
def __sdup(s) = s.dup
def __handle(s) = 1024
def __ld(address) = 1_000_000
def __str_replace_bytes(s, r) = s.replace(r)

count = 0
[:sub!, :gsub!].each do |method|
  [["abc", "b", "b"], ["abc", "z", "z"], ["aaa", "a", "a"], ["abc", "b", "B"]].each do |text, pat, rep|
    expected_text = text.dup
    expected_result = expected_text.public_send(method, pat, rep)
    actual_text = text.dup
    actual_result = send(method == :sub! ? :__str_sub_bang : :__str_gsub_bang, actual_text, pat, rep)
    abort "#{method} result" unless actual_result == expected_result
    abort "#{method} mutation" unless actual_text == expected_text
    abort "#{method} identity" if actual_result && !actual_result.equal?(actual_text)
    count += 1
  end
end
puts "string substitution bang: #{count} cases passed"
