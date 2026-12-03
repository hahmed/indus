require "minitest/autorun"
require "open3"
require "rbconfig"

class WaitRegistrationTest < Minitest::Test
  {
    "cv" => ":blocked\n:ready\n:done\n:done\n",
    "mutex" => ":blocked\n:ready\nfalse\n",
    "monitor" => ":blocked\n:ready\nfalse\n",
    "broadcast" => ":blocked\n:ready\n:done\n:done\n",
  }.each do |kind, expected|
    define_method("test_stale_#{kind}_entry_does_not_wake_a_later_wait") do
      path = File.expand_path("../programs/scheduler_stale_#{kind}.rb", __dir__)
      stdout, stderr, status = Open3.capture3(RbConfig.ruby, path)
      assert status.success?, stderr
      assert_empty stderr
      assert_equal expected, stdout
    end
  end

  def test_rejoining_uses_the_new_registration_order_after_collection
    path = File.expand_path("../programs/scheduler_join_registrations.rb", __dir__)
    stdout, stderr, status = Open3.capture3(RbConfig.ruby, path)
    assert status.success?, stderr
    assert_empty stderr
    assert_equal "other:123-result\n" * 11 + "first:123-result\n:done\ntrue\n", stdout
  end
end
