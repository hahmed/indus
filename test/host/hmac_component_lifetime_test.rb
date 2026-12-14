require "minitest/autorun"
require "fiddle"
require "json"
require "tmpdir"
require "open3"
require "rbconfig"
require_relative "../../experiments/semantic-import/hmac/prepare"

class HMACComponentLifetimeTest < Minitest::Test
  def setup
    @crypto = ENV["INDUS_LIBCRYPTO"]
    @include = ENV["INDUS_OPENSSL_INCLUDE"] || RbConfig::CONFIG["includedir"]
    skip "set INDUS_LIBCRYPTO to run pinned HMAC component lifetime test" unless @crypto && File.file?(@crypto) && File.directory?(@include)
    @dir = Dir.mktmpdir("indus-hmac-lifetime")
    @prepared = File.join(@dir, "prepared")
    HMACPreparation.prepare(@prepared, crypto: @crypto, include_dir: @include)
    @manifest = JSON.parse(File.read(File.join(@prepared, "component.json")))
    @provider_handle = Fiddle.dlopen(@crypto)
    @lib = Fiddle.dlopen(@manifest.fetch("library"))
  end

  def teardown
    FileUtils.remove_entry(@dir) if @dir && File.exist?(@dir)
  end

  def fn(name, args, result)
    Fiddle::Function.new(@lib["hc_#{name}"], args, result, need_gvl: true)
  end

  def test_sustained_error_copy_and_stale_generation_rejection
    p, w, v = Fiddle::TYPE_VOIDP, Fiddle::TYPE_SIZE_T, Fiddle::TYPE_VOID
    open_fn = fn("open", [], p)
    close_fn = fn("close", [p], v)
    alloc_fn = fn("arena_alloc", [p], p)
    invoke_fn = fn("arena_invoke", [p, w, p, p, w, p, w, p], p)
    mark_fn = fn("gc_mark", [p, p, w], v)
    sweep_fn = fn("gc_sweep", [p, w], v)
    needs_gc_fn = fn("needs_gc", [p], w)
    clear_scratch_fn = fn("clear_scratch", [p], v)
    probe_fn = fn("error_probe", [p], v)
    status_fn = fn("status", [p], w)
    error_fn = fn("error", [p], p)
    length_fn = fn("length", [p, p], w)
    byte_fn = fn("byte", [p, p, w], w)
    live_fn = fn("live", [], w)
    swept_fn = fn("swept", [], w)
    peak_fn = fn("typed_peak", [], w)
    scratch_fn = fn("scratch_count", [p], w)
    scratch_peak_fn = fn("scratch_peak", [], w)

    arena = open_fn.call
    begin
      epoch = 1

      # 1. Stale recycled generation-tagged handle rejection.
      h1 = alloc_fn.call(arena)
      refute h1.null?
      sweep_fn.call(arena, epoch) # h1 not marked -> swept, generation bumped
      epoch += 1
      assert_equal 0, live_fn.call

      h2 = alloc_fn.call(arena)
      refute h2.null?
      refute_equal h1.to_i, h2.to_i, "recycled slot must advance generation"

      key = Fiddle::Pointer["Jefe"]
      sha1 = Fiddle::Pointer["SHA1"]
      invoke_fn.call(arena, 0, h1, key, 4, sha1, 4, Fiddle::NULL)
      assert_equal 2, status_fn.call(arena)
      assert_equal "unknown native compatibility value", error_fn.call(arena).to_s
      clear_scratch_fn.call(arena)
      assert_equal 0, scratch_fn.call(arena)

      # Stale h1 mark must NOT keep h2 alive across sweep.
      mark_fn.call(arena, h1, epoch)
      sweep_fn.call(arena, epoch)
      epoch += 1
      assert_equal 0, live_fn.call

      # 2. Sustained error-probe path (5000x, well past legacy 1021 ceiling).
      5000.times do
        probe_fn.call(arena)
        assert_equal 1, status_fn.call(arena)
        assert_includes error_fn.call(arena).to_s, "component error probe"
        clear_scratch_fn.call(arena)
      end
      assert_equal 0, scratch_fn.call(arena)
      assert_operator scratch_peak_fn.call, :<=, 8

      # 3. Sustained failed initialize path (5000x, swept on pressure).
      bad = Fiddle::Pointer["SHA1\0"]
      5000.times do
        if needs_gc_fn.call(arena) != 0
          sweep_fn.call(arena, epoch)
          epoch += 1
        end
        obj = alloc_fn.call(arena)
        invoke_fn.call(arena, 0, obj, key, 4, bad, 5, Fiddle::NULL)
        assert_equal 2, status_fn.call(arena)
        clear_scratch_fn.call(arena)
      end
      sweep_fn.call(arena, epoch)
      epoch += 1
      assert_equal 0, live_fn.call

      # 4. Sustained initialize_copy path (2000x, original + copy independent).
      base = alloc_fn.call(arena)
      invoke_fn.call(arena, 0, base, key, 4, sha1, 4, Fiddle::NULL)
      assert_equal 0, status_fn.call(arena)
      part1 = Fiddle::Pointer["what do ya want "]
      part2 = Fiddle::Pointer["for nothing?"]
      invoke_fn.call(arena, 4, base, part1, 16, Fiddle::NULL, 0, Fiddle::NULL)
      assert_equal 0, status_fn.call(arena)
      clear_scratch_fn.call(arena)

      2000.times do
        if needs_gc_fn.call(arena) != 0
          mark_fn.call(arena, base, epoch)
          sweep_fn.call(arena, epoch)
          epoch += 1
        end
        copy = alloc_fn.call(arena)
        invoke_fn.call(arena, 1, copy, Fiddle::NULL, 0, Fiddle::NULL, 0, base)
        assert_equal 0, status_fn.call(arena)
        invoke_fn.call(arena, 4, copy, part2, 12, Fiddle::NULL, 0, Fiddle::NULL)
        assert_equal 0, status_fn.call(arena)
        res = invoke_fn.call(arena, 6, copy, Fiddle::NULL, 0, Fiddle::NULL, 0, Fiddle::NULL)
        assert_equal 0, status_fn.call(arena)
        assert_equal 40, length_fn.call(arena, res)
        clear_scratch_fn.call(arena)
      end

      mark_fn.call(arena, base, epoch)
      sweep_fn.call(arena, epoch)
      assert_equal 1, live_fn.call
      assert_operator peak_fn.call, :<=, 300
      assert_operator swept_fn.call, :>=, 7000
    ensure
      close_fn.call(arena)
    end
    assert_equal 0, live_fn.call
  end
end
