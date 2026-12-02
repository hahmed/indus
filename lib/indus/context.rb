# Low-level arm64 coroutine context. No Ruby/GC/scheduler policy lives here.
module Indus
  module Context
    INTEGER_REGISTERS = (19..30).to_a.freeze
    FLOAT_REGISTERS = (8..15).to_a.freeze
    SP_OFFSET = INTEGER_REGISTERS.size * 8
    FLOAT_OFFSET = SP_OFFSET + 8
    BYTES = (FLOAT_OFFSET + FLOAT_REGISTERS.size * 8 + 15) & ~15

    def self.integer_offset(register) = (register - 19) * 8

    # x0 = outgoing context, x1 = incoming context, x2 = transfer word.
    # Returns the transfer word in x0 at the incoming context's saved LR.
    # Saves the ABI-preserved low 64 bits of d8..d15, not full SIMD values.
    # Runtime callers MUST publish GC roots and save handler state separately.
    # x27/x28 are preserved as ABI registers here; compiled Fiber entry wrappers
    # must refresh shared heap state rather than use a stale saved bump pointer.
    def self.emit_switch(asm, label: :__context_switch)
      asm.label(label)
      INTEGER_REGISTERS.each { |r| asm.str_off(r, 0, integer_offset(r)) }
      asm.add_sp_off(9, 0)
      asm.str_off(9, 0, SP_OFFSET)
      FLOAT_REGISTERS.each_with_index { |r, i| asm.fstr_off(r, 0, FLOAT_OFFSET + i * 8) }
      INTEGER_REGISTERS.each { |r| asm.ldr_off(r, 1, integer_offset(r)) }
      FLOAT_REGISTERS.each_with_index { |r, i| asm.fldr_off(r, 1, FLOAT_OFFSET + i * 8) }
      asm.ldr_off(9, 1, SP_OFFSET)
      asm.emit(0x9100013F) # mov sp, x9 (add sp, x9, #0)
      asm.mov(0, 2)
      asm.ret
    end
  end
end
