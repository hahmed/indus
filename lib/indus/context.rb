# arm64 coroutine switching plus the GC/handler bookkeeping at runtime entry.
module Indus
  module Context
    INTEGER_REGISTERS = (19..30).to_a.freeze
    FLOAT_REGISTERS = (8..15).to_a.freeze
    SP_OFFSET = INTEGER_REGISTERS.size * 8
    FLOAT_OFFSET = SP_OFFSET + 8
    BYTES = (FLOAT_OFFSET + FLOAT_REGISTERS.size * 8 + 15) & ~15

    REGISTRY_OFFSET = BYTES
    HANDLER_OFFSET = BYTES + 16
    FRAME_OFFSET = BYTES + 32
    RECORD_BYTES = BYTES + 80 # includes stack mapping, length and fixed resumer

    # Internal runtime entry: records must be nonmoving and registered separately.
    # Its synthetic child frame lets the collector map the suspended caller.
    def self.emit_runtime_switch(asm)
      asm.label(:__runtime_context_switch)
      # 0 created, 1 completed, 2 running, 3 suspended.
      asm.ldr_off(9, 0, BYTES + 24)
      asm.cmpi(9, 1)
      completed = asm.uniq
      asm.bcond(:eq, completed)
      asm.mov_imm(9, 3)
      asm.str_off(9, 0, BYTES + 24)
      asm.label(completed)
      asm.mov_imm(9, 2)
      asm.str_off(9, 1, BYTES + 24)
      asm.str_off(29, 0, FRAME_OFFSET)
      asm.str_off(30, 0, FRAME_OFFSET + 8)
      asm.addi(9, 0, FRAME_OFFSET)
      asm.str_off(9, 0, REGISTRY_OFFSET + 8)
      asm.ldr_off(9, Asm::GBASE, asm.global(:__try_top))
      asm.str_off(9, 0, HANDLER_OFFSET)
      asm.str_off(Asm::HEAP, Asm::GBASE, asm.global(:__context_heap))
      asm.sub_sp(16)
      asm.str(30, 0)
      asm.str(0, 8)
      asm.bl(:__context_switch)
      asm.ldr(9, 8)
      asm.mov_imm(10, 0)
      asm.str_off(10, 9, REGISTRY_OFFSET + 8)
      asm.ldr_off(10, 9, HANDLER_OFFSET)
      asm.str_off(10, Asm::GBASE, asm.global(:__try_top))
      asm.ldr_off(Asm::HEAP, Asm::GBASE, asm.global(:__context_heap))
      asm.ldr(30, 0)
      asm.add_sp(16)
      asm.ret
      asm.label(:__context_bootstrap)
      asm.mov_imm(9, 0)
      asm.str_off(9, 19, REGISTRY_OFFSET + 8)
      asm.ldr_off(9, 19, HANDLER_OFFSET)
      asm.str_off(9, Asm::GBASE, asm.global(:__try_top))
      asm.ldr_off(Asm::HEAP, Asm::GBASE, asm.global(:__context_heap))
      asm.mov(1, 19)
      asm.mov(2, 20)
      asm.blr(21) # internal entry ABI: transfer word, own record, resumer record
      asm.mov(2, 0)
      asm.mov_imm(9, 1)
      asm.str_off(9, 19, BYTES + 24) # completion flag; owner may now release the stack
      asm.mov(0, 19)
      asm.mov(1, 20)
      asm.bl(:__runtime_context_switch)
      asm.emit(0xD4200000) # an ended context must never be resumed
      emit_switch(asm)
    end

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
