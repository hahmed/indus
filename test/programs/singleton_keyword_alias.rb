class SingletonAliasProof
  class << self
    def answer(number = 3)
      number + 1
    end
    alias captured_answer answer
    def answer(number = 3)
      number + 100
    end
  end
end
puts SingletonAliasProof.captured_answer
puts SingletonAliasProof.captured_answer(8)
puts SingletonAliasProof.answer
