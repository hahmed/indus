require "minitest/autorun"
require_relative "../../lib/indus"

class BigLimbFixtureTest < Minitest::Test
  def test_private_limb_fixture_stays_natural
    unit = compile_fixture("big_private_limb_joins.rb")
    %i[__big_pow __big_pow_mod __big_divmod_mag].each do |name|
      function = unit.funcs.find { _1.name == name }
      assert function, name.to_s
      refute_includes function.all.map(&:ty), :dyn, name.to_s
    end
  end

  def test_user_named_and_ordinary_merges_do_not_gain_private_storage
    unit = compile_fixture("big_user_array_identity.rb")
    %i[__big_user_mix ordinary_mix].each do |name|
      function = unit.funcs.find { _1.name == name }
      assert function, name.to_s
      assert_equal :dyn, function.rtype, name.to_s
      assert_equal [:bool, [:arr, :dyn]], function.ptypes, name.to_s
      refute unit.lower.big_limb_function?(function), name.to_s
      tags = function.all.select { _1.op == :box }.map { _1.args[1] }
      assert_equal [Indus::Types::BIG, [:arr, :dyn]].sort_by(&:to_s), tags.sort_by(&:to_s), name.to_s
    end
  end

  private
    def compile_fixture(name)
      Indus.compile(File.read(File.expand_path("../programs/#{name}", __dir__)))
    end
end
