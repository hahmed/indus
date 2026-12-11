require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"

class TypeConvergenceTest < Minitest::Test
  # Reduced from IPAddr's IN6MASK reads, prefix and mask field writers, and
  # array-helper dependencies. Uncalled instance writers must not cause the
  # scalar Bignum's limb storage to be reboxed as an ordinary Array.
  METHODS = [
    'def initialize; @mask = 7; end',
    'def uncalled_string_mask; @mask = "255.255.255.0"; end',
    'def prefix; LIMIT ^ @mask; end',
    'def render(value); [LIMIT, value].join(":"); end',
  ].freeze

  def test_big_leaves_do_not_share_array_element_identity
    require_relative '../../lib/indus'
    big = Indus::Types::BIG
    array = [:arr, :int]
    assert_equal big, Indus::Types.join_elem(big, :int)
    assert_equal :dyn, Indus::Types.join_elem(big, array)
    assert_equal :dyn, Indus::Types.join_elem(array, big)
    refute Indus::Types.same_representation?(big, array)
    assert Indus::Types.same_representation?(big, big)
  end

  def test_unknown_field_receiver_in_unused_copy_body_is_not_given_a_slot_layout
    require_relative '../../lib/indus'
    methods = [
      'attr_reader :mask',
      'def initialize; @mask = 7; end',
      'def set(value); @mask = value; self; end',
      <<~RUBY,
        def copied_mask
          copy = self.clone.set(1)
          copy.instance_variable_set(:@mask, LIMIT)
          copy
        end
      RUBY
    ]
    [methods, methods.reverse].each do |declarations|
      source = <<~RUBY
        LIMIT = 0xffffffffffffffffffffffffffffffff
        class RefusalMask
          #{declarations.join("\n")}
        end
        puts "loaded"
        puts RefusalMask.new.set(LIMIT).mask
      RUBY
      assert_settled_output(source)
      error = assert_raises(Indus::RequireError) { Indus.compile(source + "RefusalMask.new.copied_mask\n") }
      assert_includes error.message, 'dup/clone of an object'
    end
  end

  def test_string_parameter_indexing_waits_for_settlement
    require_relative '../../lib/indus'
    state = %i[@settled @settled_epoch @discovery_epoch].to_h do |name|
      [name, Indus::Types.instance_variable_get(name)]
    end
    function = Indus::Func.new(:pending_slice, 1)
    function.ptypes = [:str]
    block = function.new_block(:entry)
    first = Indus::Inst.new(:const, [0]).tap { _1.ty = :int }
    length = Indus::Inst.new(:const, [1]).tap { _1.ty = :int }
    index = Indus::Inst.new(:idx, [function.params[0], first, length])
    block << index
    Indus::Types.instance_variable_set(:@settled, false)
    Indus::Types.index(function, index)
    assert_equal :idx, index.op
    assert_nil index.assumed
    Indus::Types.instance_variable_set(:@settled, true)
    Indus::Types.instance_variable_set(:@settled_epoch, 0)
    Indus::Types.instance_variable_set(:@discovery_epoch, 0)
    Indus::Types.index(function, index)
    assert_equal :ssub, index.op
    assert_equal [function.params[0], :str], index.assumed
  ensure
    state&.each { |name, value| Indus::Types.instance_variable_set(name, value) }
  end

  def test_string_index_binding_reopens_without_retaining_synthetic_length_or_proof
    require_relative '../../lib/indus'
    state = %i[@settled @settled_epoch @discovery_epoch].to_h do |name|
      [name, Indus::Types.instance_variable_get(name)]
    end
    Indus::Types.instance_variable_set(:@settled, true)
    Indus::Types.instance_variable_set(:@settled_epoch, 0)
    Indus::Types.instance_variable_set(:@discovery_epoch, 0)
    [1, 2].each do |arity|
      function = Indus::Func.new(:reopening_slice, 1)
      function.ptypes = [:str]
      block = function.new_block(:entry)
      arguments = [function.params[0], *Array.new(arity) { Indus::Inst.new(:const, [1]).tap { _1.ty = :int } }]
      index = block << Indus::Inst.new(:idx, arguments.dup)
      Indus::Types.index(function, index)
      assert_equal :ssub, index.op
      refute Indus::Types.reopen_string_index(function, index)
      assert_equal [function.params[0], :str], index.assumed
      function.ptypes = [:dyn]
      assert Indus::Types.reopen_string_index(function, index)
      assert_equal :idx, index.op
      assert_equal arguments, index.args
      assert_nil index.ty
      assert_nil index.assumed # this binding was cancelled, not certified
      refute Indus::Types.reopen_string_index(function, index)
    end
  ensure
    state&.each { |name, value| Indus::Types.instance_variable_set(name, value) }
  end

  def test_dynamic_single_index_preserves_string_and_array_results_in_call_order_variants
    calls = ['IndexedValue.new("ab").first', 'IndexedValue.new([7, 8]).first']
    [calls, calls.reverse].each do |order|
      source = <<~RUBY
        class IndexedValue
          def initialize(value); @value = value; end
          def first; @value[0]; end
        end
        #{order.map { "puts #{_1}" }.join("\n")}
        puts "abcd"[0, 2]
        puts [1, 2, 3][0, 2].join(":")
      RUBY
      assert_settled_output(source)
    end
  end

  def test_dynamic_slice_cannot_use_single_key_helper_abi
    require_relative '../../lib/indus'
    methods = [
      'def initialize; @value = "abcd"; end',
      'def unused_writer; @value = [1, 2]; end',
      'def slice; @value[0, 2]; end',
    ]
    [methods, methods.reverse].each do |declarations|
      source = <<~RUBY
        class DynamicSlice
          #{declarations.join("\n")}
        end
        puts "loaded"
      RUBY
      assert_settled_output(source)
      error = assert_raises(Indus::RequireError) { Indus.compile(source + "puts DynamicSlice.new.slice\n") }
      assert_includes error.message, 'multi-argument indexing on a dynamic receiver'
    end
  end

  def test_caller_owned_split_conversion_does_not_pollute_regex_capture_strings
    methods = [
      <<~RUBY,
        def total(input)
          parts = input.is_a?(String) ? input.split('.') : input
          alias_parts = parts
          parts[0] = '9'
          GC.start
          raise 'alias lost' unless alias_parts[0] == '9'
          parts.inject(0) { |sum, item| sum + item.to_i }
        end
      RUBY
      <<~RUBY,
        def captured_segment
          segment = 'x/y'.split('/', 2)[0]
          segment =~ /(x)(z)?/
          GC.start
          puts $1
          puts $2.nil?
          puts $3.nil?
          [[0, 0], [-1, 1], [1, 1], [2, 1], [-2, 1], [0, -1], [0, 4]].each do |start, length|
            piece = segment[start, length]
            puts piece.nil?
            puts piece unless piece.nil?
          end
          segment =~ /missing/
          puts $1.nil?
          puts $2.nil?
        end
      RUBY
    ]
    calls = ['puts total("1.2")', 'puts total(["3", 4])', 'captured_segment']
    [methods, methods.reverse].each do |declarations|
      [calls, calls.reverse].each do |order|
        assert_settled_output(declarations.join("\n") + order.join("\n"))
      end
    end
  end

  def test_known_custom_slice_dispatch_is_not_replaced_with_string_slicing
    assert_settled_output(<<~RUBY)
      class CustomSlice
        def [](start, length)
          "custom:" + start.to_s + ":" + length.to_s
        end
      end
      puts CustomSlice.new[-1, 0]
    RUBY
  end

  def test_fresh_array_proof_rejects_borrowed_escaped_and_allocation_free_results
    require_relative '../../lib/indus'
    fresh = Indus::Func.new(:__fresh_array_test, 0)
    fresh.ptypes = []
    block = fresh.new_block(:entry)
    array = block << Indus::Inst.new(:anew, [])
    block << Indus::Inst.new(:ret, [array])
    assert Indus::Types.fresh_array_result?(fresh)
    block.insts.insert(1, Indus::Inst.new(:gset, [:$escaped_array, array]))
    refute Indus::Types.fresh_array_result?(fresh)

    borrowed = Indus::Func.new(:__borrowed_array_test, 1)
    borrowed.ptypes = [[:arr, :str]]
    borrowed.new_block(:entry) << Indus::Inst.new(:ret, [borrowed.params[0]])
    refute Indus::Types.fresh_array_result?(borrowed)

    cycle = Indus::Func.new(:__array_cycle_test, 0)
    cycle.ptypes = []
    loop_block = cycle.new_block(:loop)
    phi = loop_block.phi
    phi.args = [[loop_block, phi]]
    loop_block << Indus::Inst.new(:ret, [phi])
    refute Indus::Types.fresh_array_result?(cycle)
  end

  def test_big_leaf_and_container_flows_settle_with_method_and_call_order_variants
    [METHODS, METHODS.reverse].each do |methods|
      [['"mask"', '7'], ['7', '"mask"']].each do |arguments|
        source = <<~RUBY
          LIMIT = 0xffffffffffffffffffffffffffffffff
          class MaskCycle
            #{methods.join("\n")}
          end
          instance = MaskCycle.new
          #{arguments.map { "puts instance.render(#{_1})" }.join("\n")}
          puts [[1, 2], "marker"].join(":")
          INTS = [1, 2]
          WORDS = ["a", "b"]
          puts [INTS, WORDS, LIMIT].join(":")
        RUBY
        assert_settled_output(source)
      end
    end
  end

  def test_globals_larger_than_one_page_survive_heap_allocation_and_collection
    globals = 1100.times.map { |index| "$layout_#{index} = #{"global-#{index}".dump}" }
    source = (globals + [
      'puts $layout_0', 'puts $layout_1099',
      '3.times { Array.new(100000, 7); GC.start }',
      'puts $layout_0', 'puts $layout_1099',
    ]).join("\n")
    assert_settled_output(source)
  end

  def test_freeze_identity_with_distinct_hash_value_representations
    [false, true].each do |reverse_calls|
      [false, true].each do |reverse_declarations|
        declarations = [
          'def identity(value); value.freeze; end',
          'def display(value); puts identity(value)[:k]; end',
        ]
        declarations.reverse! if reverse_declarations
        calls = ['display({k: 7})', 'display({k: "text"})']
        calls.reverse! if reverse_calls
        assert_settled_output((declarations + calls).join("\n"))
      end
    end
  end

  private
    def assert_settled_output(source)
      root = File.expand_path('../..', __dir__)
      types_path = File.join(root, 'lib/indus/types.rb')
      round_line = File.readlines(types_path).index { _1.strip == 'changed = false' } + 1
      want, oracle_error, oracle = Open3.capture3(RbConfig.ruby, '-e', source)
      assert oracle.success?, oracle_error
      runner = <<~RUBY
        require #{File.join(root, 'lib/indus').dump}
        rounds = 0
        phases = []
        trace = TracePoint.new(:line) do |event|
          if event.path == #{types_path.dump} && event.method_id == :run && event.lineno == #{round_line}
            rounds += 1
            phases << Indus::Types.instance_variable_get(:@settled)
            raise 'typing exceeded regression budget' if rounds > 40
          end
        end
        trace.enable
        unit = Indus.compile(#{source.dump})
        trace.disable
        warn "rounds=\#{rounds};settled=\#{phases.include?(true)}"
        Indus::Metal.run(unit)
      RUBY
      Dir.mktmpdir('indus-type-convergence') do |directory|
        path = File.join(directory, 'run.rb')
        File.write(path, runner)
        got, errors, status = Open3.capture3('timeout', '-k', '2', '30', RbConfig.ruby, path)
        assert status.success?, "#{errors}\nObserved stdout: #{got.inspect}"
        assert_equal want, got
        count = errors.match(/rounds=(\d+);settled=true/)
        assert count, errors
        assert_operator count[1].to_i, :<=, 40
      end
    end
end
