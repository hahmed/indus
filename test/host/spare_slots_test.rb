require "minitest/autorun"
require_relative "../../lib/indus/ir"

class SpareSlotsTest < Minitest::Test
  def test_user_prefixes_do_not_alias_reserved_storage
    klass = Indus::Klass.new(:Record)
    klass.ivar(:@__spare0)
    klass.ivar(:@__context)
    klass.reserve_spares
    assert_equal 2, klass.spare_base
    assert_equal 6, klass.ivars.size
    assert_empty klass.spare_ivars & [:@__spare0, :@__context]
    assert_equal 2, klass.claim_spare(:@fresh)
    assert_equal [:@__spare0, :@__context, :@fresh], klass.ivars - klass.spare_ivars
    assert_equal :@fresh, klass.dyn_ivars.first
  end

  def test_inherited_spare_offsets_and_claims_are_independent
    parent = Indus::Klass.new(:Parent)
    parent.ivar(:@__spare0)
    parent.reserve_spares
    child = Indus::Klass.new(:Child, parent)
    child.reserve_spares
    assert_equal parent.ivars, child.ivars
    assert_equal parent.spare_base, child.spare_base
    assert_equal 1, child.claim_spare(:@child)
    refute_includes parent.ivars, :@child
    assert_equal 4, parent.spare_ivars.size
    assert_equal 3, child.spare_ivars.size
  end

  def test_singleton_layout_shares_reserved_storage
    base = Indus::Klass.new(:Record)
    base.ivar(:@__spare0)
    base.reserve_spares
    singleton = Indus::Klass.new(:Singleton, base)
    singleton.share_ivars(base)
    assert_same base.ivars, singleton.ivars
    assert_same base.spare_ivars, singleton.spare_ivars
    assert_same base.dyn_ivars, singleton.dyn_ivars
    assert_equal 1, singleton.claim_spare(:@fresh)
    assert_equal :@fresh, base.ivars[1]
    assert_equal 3, base.spare_ivars.size
  end

  def test_exhaustion_and_repeat_reservation
    klass = Indus::Klass.new(:Record)
    klass.reserve_spares
    klass.reserve_spares
    assert_equal 4, klass.ivars.size
    4.times { |i| assert_equal i, klass.claim_spare(:"@field#{i}") }
    assert_empty klass.spare_ivars
    assert_raises(RuntimeError) { klass.claim_spare(:@overflow) }
  end
end
