# Run machine code in-process: mmap, copy, mprotect, jump.
# Also hosts the resident compiler: when the program reaches a seam, the
# generated code calls back here; we compile the new method and rewrite its
# slot in the globals area. That slot write is the world-age bump.
module Indus
  module Metal
    LIBC = Fiddle::Handle::DEFAULT
    MMAP = Fiddle::Function.new(LIBC["mmap"], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_SIZE_T, Fiddle::TYPE_INT, Fiddle::TYPE_INT, Fiddle::TYPE_INT, Fiddle::TYPE_LONG], Fiddle::TYPE_VOIDP)
    MPROTECT = Fiddle::Function.new(LIBC["mprotect"], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_SIZE_T, Fiddle::TYPE_INT], Fiddle::TYPE_INT)
    ICACHE = Fiddle::Function.new(LIBC["sys_icache_invalidate"], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_SIZE_T], Fiddle::TYPE_VOID)

    def self.place(code)
      size = (code.bytesize + 4095) & ~4095
      mem = MMAP.call(nil, size, 3, 0x1002, -1, 0)
      raise "mmap failed" if mem.to_i == -1
      mem[0, code.bytesize] = code
      raise "mprotect failed" unless MPROTECT.call(mem, size, 5).zero?
      ICACHE.call(mem, size)
      mem
    end

    def self.run(unit)
      mem = place(unit.code)
      $stderr.puts "indus: code at 0x#{mem.to_i.to_s(16)}" if ENV["INDUS_DEBUG"]
      global_bytes = unit.asm.globals_bytes
      heap_bytes = [1 << 28, (GC.enabled? ? GC.semispace_bytes : 0)].max + global_bytes
      heap = MMAP.call(nil, heap_bytes, 3, 0x1002, -1, 0)
      heap[unit.globals.fetch(:__gc_from_end), 8] = [heap.to_i + heap_bytes].pack("Q") # rt_alloc's bound, GC or not
      if GC.enabled?
        size = GC.semispace_bytes
        from = heap.to_i + global_bytes
        to = MMAP.call(nil, size, 3, 0x1002, -1, 0).to_i
        bitmap = MMAP.call(nil, size / 128 + 4096, 3, 0x1002, -1, 0).to_i
        work = MMAP.call(nil, 1 << 26, 3, 0x1002, -1, 0).to_i
        g = unit.globals
        { __gc_limit: from + size - (1 << 20), __gc_from: from, __gc_from_end: from + size,
          __gc_to: to, __gc_to_end: to + size, __gc_bitmap: bitmap, __gc_work: work }.each { |k, v| heap[g.fetch(k), 8] = [v].pack("Q") }
      end
      unless unit.seams.empty?
        # the resident compiler, reachable from machine code
        cb = Fiddle::Closure::BlockCaller.new(Fiddle::TYPE_LONG, [Fiddle::TYPE_LONG, Fiddle::TYPE_LONG]) do |id, strh|
          klass, src = unit.seams[id]
          src ||= Fiddle::Pointer.new(strh)[0, Fiddle::Pointer.new(strh - 8)[0, 8].unpack1("Q")] # the code string's bytes: [-8] len, bytes at the handle
          t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          Prism.parse(src).value.statements.body.grep(Prism::DefNode).each do |d|
            code, off, f, tables_off = Indus.compile_method(unit, mem.to_i, klass, d)
            blob = place(code).to_i
            addr = blob + off
            if tables_off # link this unit's GC tables into the collector's chain
              rec = MMAP.call(nil, 4096, 3, 0x1002, -1, 0)
              rec[0, 24] = [heap[unit.globals.fetch(:__gc_extra), 8].unpack1("Q"), blob, blob + tables_off].pack("QQQ")
              heap[unit.globals.fetch(:__gc_extra), 8] = [rec.to_i].pack("Q")
              @keep_recs = (@keep_recs || []) << rec
            end
            method = f.name.to_s.split("@").first # Greeter#hello
            heap[unit.globals.fetch(:"m_#{method}"), 8] = [addr].pack("Q")
            $stderr.puts "indus: seam #{id}: recompiled #{method} (#{code.bytesize} bytes) in #{((Process.clock_gettime(Process::CLOCK_MONOTONIC) - t) * 1000).round(2)} ms; slot rewritten, world moved on" if ENV["SEAM_LOG"]
          end
          0
        end
        heap[unit.globals.fetch(:__seam_cb), 8] = [cb.to_i].pack("Q")
        @keep = cb # must outlive the run
      end
      r = Fiddle::Function.new(mem, [Fiddle::TYPE_VOIDP], Fiddle::TYPE_LONG).call(heap)
      if ENV["HEAP"] && (off = unit.globals[:__heap_end])
        if GC.enabled?
          endp = heap[off, 8].unpack1("Q"); from = heap[unit.globals[:__gc_from], 8].unpack1("Q")
          used = endp - from; n = heap[unit.globals[:__gc_count], 8].unpack1("Q")
          total = heap[unit.globals[:__gc_allocated], 8].unpack1("Q") + used # bytes that reached the heap (regions and stack objects excluded)
          $stderr.puts "indus: heap #{used >= 1 << 20 ? "#{(used / 1048576.0).round(1)} MB" : "#{used / 1024} KB"} live-ish after #{n} collections, #{(total / 1048576.0).round(1)} MB allocated"
        else
          used = heap[off, 8].unpack1("Q") - heap.to_i - global_bytes
          $stderr.puts "indus: heap #{used >= 1 << 20 ? "#{(used / 1048576.0).round(1)} MB" : "#{used / 1024} KB"}"
        end
      end
      r
    end
  end
end
