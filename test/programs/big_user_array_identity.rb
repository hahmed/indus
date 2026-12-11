def __big_user_mix(flag, array)
  flag ? 2**64 : array
end

def ordinary_mix(flag, array)
  flag ? 2**64 : array
end

array = [1, 2]
named_alias = __big_user_mix(false, array)
ordinary_alias = ordinary_mix(false, array)
mixed = [__big_user_mix(true, array), ordinary_alias]

array[0] = 9
p named_alias[0]
p ordinary_alias[0]
p mixed[1][0]
named_alias[1] = 7
p array[1]
p ordinary_alias[1]
p mixed[1][1]
p mixed[0]
p named_alias.is_a?(Array)
p ordinary_alias.is_a?(Array)
