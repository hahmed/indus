require "minitest/autorun"
require "open3"
require_relative "../../lib/indus"
require_relative "../../lib/indus/context"

class ContextTest < Minitest::Test
  def test_yielded_child_and_suspended_parent_both_survive_relocation
    compiler = File.expand_path("../../bin/indus", __dir__)
    program = File.expand_path("../fixtures/context/yield_roots.rb", __dir__)
    out, err, status = Open3.capture3({ "INDUS_HEAP_MB" => "2", "HEAP" => "1" },
      "timeout", "-k", "2", "20", compiler, program)
    assert status.success?, err
    assert_equal "42\n321-child\ntrue\n42\n123-parent\ntrue\n1\n", out
    assert_includes err, "after 2 collections"
  end

  def test_nested_suspended_stacks_are_both_relocated
    compiler = File.expand_path("../../bin/indus", __dir__)
    program = File.expand_path("../fixtures/context/nested_roots.rb", __dir__)
    out, err, status = Open3.capture3({ "INDUS_HEAP_MB" => "2", "HEAP" => "1" },
      "timeout", "-k", "2", "20", compiler, program)
    assert status.success?, err
    assert_equal "11\n20\n77-outer\ntrue\n99-deep\ntrue\n31\n40\n", out
    assert_includes err, "after 1 collections"
  end

  def test_context_owned_closure_and_its_fields_are_relocated_after_creator_returns
    compiler = File.expand_path("../../bin/indus", __dir__)
    program = File.expand_path("../fixtures/context/captured_closure.rb", __dir__)
    out, err, status = Open3.capture3({ "INDUS_HEAP_MB" => "2", "HEAP" => "1" },
      "timeout", "-k", "2", "20", compiler, program)
    assert status.success?, err
    assert_equal "true\n11\n", out
    assert_includes err, "after 1 collections"
  end

  def test_context_invokes_existing_closure_after_creator_returns_and_collection
    compiler = File.expand_path("../../bin/indus", __dir__)
    program = File.expand_path("../fixtures/context/invoke_closure.rb", __dir__)
    out, err, status = Open3.capture3({ "INDUS_HEAP_MB" => "2", "HEAP" => "1" },
      "timeout", "-k", "2", "20", compiler, program)
    assert status.success?, err
    assert_equal "123-captured\n42\n", out
    assert_includes err, "after 2 collections"
  end

  def test_context_closure_shares_mutable_capture_with_parent
    compiler = File.expand_path("../../bin/indus", __dir__)
    program = File.expand_path("../fixtures/context/shared_closure.rb", __dir__)
    out, err, status = Open3.capture3({ "INDUS_HEAP_MB" => "2", "HEAP" => "1" },
      "timeout", "-k", "2", "20", compiler, program)
    assert status.success?, err
    assert_equal "42\n42\n", out
  end

  def test_context_closure_refuses_non_raw_result
    source = 'root = __mmap(4096); callback = ->(v) { "a string" }; __context_from_closure(callback, root, 65536)'
    error = assert_raises(RuntimeError) { Indus.compile(source) }
    assert_includes error.message, "raw-word result"
  end

  def test_tagged_resume_yield_and_result_survive_collection
    compiler = File.expand_path("../../bin/indus", __dir__)
    program = File.expand_path("../fixtures/context/tagged_values.rb", __dir__)
    out, err, status = Open3.capture3({ "INDUS_HEAP_MB" => "2", "HEAP" => "1" },
      "timeout", "-k", "2", "20", compiler, program)
    assert status.success?, err
    assert_equal "123-input\n[\"yielded\", 7]\n99\nresult-99\n", out
    assert_includes err, "after 3 collections"
  end

  def test_tagged_scalar_and_hash_results
    compiler = File.expand_path("../../bin/indus", __dir__)
    program = File.expand_path("../fixtures/context/tagged_matrix.rb", __dir__)
    out, err, status = Open3.capture3({ "INDUS_HEAP_MB" => "2", "HEAP" => "1" },
      "timeout", "-k", "2", "20", compiler, program)
    assert status.success?, err
    assert_equal "nil\ntrue\nfalse\n1.25\n{\"x\" => 7}\n", out
    assert_includes err, "after 5 collections"
  end

  def test_raw_context_entry_refuses_pointer_result
    error = assert_raises(RuntimeError) do
      Indus.compile('def entry(a, b, c); "not a raw word"; end; __context_entry(:entry)')
    end
    assert_includes error.message, "raw-word result"
  end

  def test_suspended_compiled_frame_is_relocated_by_collection_on_another_stack
    compiler = File.expand_path("../../bin/indus", __dir__)
    program = File.expand_path("../fixtures/context/suspended_roots.rb", __dir__)
    out, err, status = Open3.capture3({ "INDUS_HEAP_MB" => "2", "HEAP" => "1" },
      "timeout", "-k", "2", "20", compiler, program)
    assert status.success?, err
    # The raw address changes: the retained string was relocated, not merely
    # kept alive by disabling collection or pinning the suspended stack's heap.
    assert_equal "42\n123-held\ntrue\n1\ncannot resume completed context\n", out
    assert_match(/after [1-9][0-9]* collections/, err)
  end

  def test_compiled_switch_spills_live_roots_and_resumes_its_context
    source = <<~RUBY
      record = __mmap(4096)
      __gc_stack_add(record + 176, 0)
      saved = "held-" + 42.to_s
      puts __context_switch(record, record, 43)
      GC.start
      puts saved
      puts __ld(record + 184)
      __gc_stack_remove(record + 176)
      __munmap(record, 4096)
    RUBY
    compiler = File.expand_path("../../bin/indus", __dir__)
    out, err, status = Open3.capture3({ "INDUS_HEAP_MB" => "2", "HEAP" => "1" },
      "timeout", "-k", "2", "20", compiler, "-e", source)
    assert status.success?, err
    assert_equal "43\nheld-42\n0\n", out
    assert_match(/after [1-9][0-9]* collections/, err)
  end

  def test_switches_twice_on_a_guarded_native_stack
    context = Indus::Context
    root = Fiddle::Pointer.malloc(context::BYTES, Fiddle::RUBY_FREE)
    child = Fiddle::Pointer.malloc(context::BYTES, Fiddle::RUBY_FREE)
    root[0, context::BYTES] = "\0" * context::BYTES
    child[0, context::BYTES] = "\0" * context::BYTES
    page = Fiddle::Function.new(Indus::Metal::LIBC["getpagesize"], [], Fiddle::TYPE_INT).call
    stack_size = page * 4
    total = stack_size + page * 2
    stack = Indus::Metal::MMAP.call(nil, total, 3, 0x1002, -1, 0)
    raise "mmap failed" if stack.to_i == -1
    code = nil
    begin
      assert_equal 0, Indus::Metal::MPROTECT.call(stack, page, 0)
      assert_equal 0, Indus::Metal::MPROTECT.call(stack.to_i + page + stack_size, page, 0)
      asm = Indus::Asm.new
      asm.label(:driver)
      asm.sub_sp(32)
      asm.stp(29, 30, 0)
      asm.str(19, 16)
      asm.str(20, 24)
      asm.mov_fp_sp
      asm.mov(19, 0)
      asm.mov(20, 1)
      asm.mov_imm(2, 40)
      asm.bl(:__context_switch)
      # Child yields 41. Resume it with 42, using the real transferred word.
      asm.addi(2, 0, 1)
      asm.mov(0, 19)
      asm.mov(1, 20)
      asm.bl(:__context_switch)
      asm.ldr(19, 16)
      asm.ldr(20, 24)
      asm.ldp(29, 30, 0)
      asm.add_sp(32)
      asm.ret

      asm.label(:child_entry)
      asm.mov_imm(22, 77)
      asm.addi(2, 0, 1)
      asm.mov(0, 20)
      asm.mov(1, 19)
      asm.bl(:__context_switch)
      asm.addi(2, 0, 1)
      asm.mov(0, 20)
      asm.mov(1, 19)
      asm.bl(:__context_switch)
      asm.ret # unreachable: the driver never resumes this context again
      context.emit_switch(asm)
      bytes = asm.resolve!
      code = Indus::Metal.place(bytes)
      put = ->(offset, value) { child[offset, 8] = [value].pack("Q") }
      put.call(context.integer_offset(19), root.to_i)
      put.call(context.integer_offset(20), child.to_i)
      put.call(context.integer_offset(30), code.to_i + asm.labels.fetch(:child_entry) * 4)
      put.call(context::SP_OFFSET, stack.to_i + page + stack_size)
      (21..28).each { |r| put.call(context.integer_offset(r), 100 + r) }
      context::FLOAT_REGISTERS.each_with_index do |_, i|
        child[context::FLOAT_OFFSET + i * 8, 8] = [1.25 + i].pack("d")
      end
      entry = Fiddle::Function.new(code.to_i + asm.labels.fetch(:driver) * 4,
        [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP], Fiddle::TYPE_LONG)
      assert_equal 43, entry.call(root, child)
      assert_equal 77, child[context.integer_offset(22), 8].unpack1("Q")
      (21..28).each do |r|
        expected = r == 22 ? 77 : 100 + r
        assert_equal expected, child[context.integer_offset(r), 8].unpack1("Q")
      end
      context::FLOAT_REGISTERS.each_with_index do |_, i|
        assert_equal 1.25 + i, child[context::FLOAT_OFFSET + i * 8, 8].unpack1("d")
      end
      saved_sp = child[context::SP_OFFSET, 8].unpack1("Q")
      assert_operator saved_sp, :>=, stack.to_i + page
      assert_operator saved_sp, :<=, stack.to_i + page + stack_size
      assert_equal 0, saved_sp % 16
    ensure
      unmap = Fiddle::Function.new(Indus::Metal::LIBC["munmap"],
        [Fiddle::TYPE_VOIDP, Fiddle::TYPE_SIZE_T], Fiddle::TYPE_INT)
      unmap.call(stack, total)
      unmap.call(code, (bytes.bytesize + page - 1) & ~(page - 1)) if code
    end
  end
end
