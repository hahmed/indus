# io-wait 0.4.0: Init_wait(void) has an empty body. The installed reference
# bundle's initializer is a single arm64 ret. Wait operations live in Ruby's
# core IO, not this extension. Loading this feature defines no methods or
# constants and performs no descriptor operations. Registry aliases supply
# require identity; this adapter does NOT provide functional IO waiting.
