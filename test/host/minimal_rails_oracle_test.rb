require "json"
require "minitest/autorun"
require "open3"
require "rbconfig"

class MinimalRailsOracleTest < Minitest::Test
  TOOL = File.expand_path("../../tools/minimal-rails-oracle", __dir__)
  APP_DIR = File.expand_path("../fixtures/minimal_rails_api", __dir__)

  def test_minimal_conventional_rails_cruby_reference_oracle
    stdout, stderr, status = Open3.capture3(RbConfig.ruby, TOOL, "--json", "--sql")
    assert status.success?, "minimal-rails-oracle failed:\n#{stderr}\n#{stdout}"

    data = JSON.parse(stdout)
    assert_equal "INTERMEDIATE_MINIMAL_CONVENTIONAL_RAILS_DB_ORACLE_NOT_FIZZY_PROOF", data.fetch("role")
    assert_equal "structural_relational", data.fetch("comparison_mode")
    assert_equal "Rails.application.call(env)", data.fetch("entry_point")

    pins = data.fetch("pins")
    assert_equal "8.2.0.alpha", pins.fetch("rails")
    assert_equal "3.2.7", pins.fetch("rack")
    assert_equal "2.9.6", pins.fetch("sqlite3")
    assert_equal "3.6.0", pins.fetch("date")
    assert_equal "2.21.2", pins.fetch("json")
    assert_equal "4.0.0", pins.fetch("openssl")
    assert_equal "2.8.3", pins.fetch("zeitwerk")
    refute pins.fetch("db_path").start_with?(File.realpath(APP_DIR)), "scratch DB must live outside fixture tree"

    assert_equal 401, data.dig("statuses", "unauth")
    assert_equal 401, data.dig("statuses", "read_only_post")
    assert_equal 201, data.dig("statuses", "write_post")
    assert_equal 200, data.dig("statuses", "read_get")

    assert_equal 0, data.dig("db_effects", "item_count_before")
    assert_equal 1, data.dig("db_effects", "item_count_after")
    assert_equal "In Review", data.dig("db_effects", "created_item", "name")
    assert_equal 1, data.dig("db_effects", "created_item", "position")

    post_body = data.dig("post_create", "body")
    get_body = data.dig("get_index", "body")
    assert_equal 1, get_body.size
    assert_equal post_body, get_body.first

    canonical = data.fetch("canonical")
    assert_equal "<item_1_id>", canonical.dig("post_body", "id")
    assert_equal "/items/<item_1_id>", canonical.fetch("post_location")
    assert_equal [canonical.fetch("post_body")], canonical.fetch("get_body")

    post_sql = data.fetch("sql_post").map { |e| e.fetch("sql") }
    assert post_sql.any? { |sql| sql.include?('INSERT INTO "items"') && sql.include?('RETURNING "id"') }
    assert post_sql.any? { |sql| sql.include?("COMMIT TRANSACTION") }
  end
end
