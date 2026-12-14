require "json"
require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"

class FizzyRequestOracleTest < Minitest::Test
  TOOL = File.expand_path("../../tools/fizzy-request-oracle", __dir__)

  def test_refuses_non_fizzy_directory
    Dir.mktmpdir("not-fizzy-") do |dir|
      stdout, stderr, status = Open3.capture3(RbConfig.ruby, TOOL, dir)
      refute status.success?, "expected non-zero exit for non-Fizzy directory"
      assert_empty stdout
      assert_match(/not a Fizzy SQLite checkout/, stderr)
    end
  end

  def test_cruby_oracle_contract_against_unchanged_fizzy
    app = ENV["FIZZY_APP"] || File.expand_path("../../../../basecamp/fizzy", __dir__)
    skip "external Fizzy checkout not present at #{app}" unless File.directory?(app)

    stdout, stderr, status = Open3.capture3(RbConfig.ruby, TOOL, app, "--json", "--sql")
    assert status.success?, "oracle failed (exit #{status.exitstatus}):\n#{stderr}\n#{stdout}"

    data = JSON.parse(stdout)
    pins = data.fetch("pins")
    assert_equal "8.2.0.alpha", pins.fetch("rails")
    assert_equal "3.2.7", pins.fetch("rack")
    assert_equal "2.9.6", pins.fetch("sqlite3")

    real_app = File.realpath(app)
    refute pins.fetch("db_path").start_with?(real_app), "scratch DB must live outside Fizzy checkout"
    assert_equal 0, data.fetch("storage_log_tmp_mtime_changes")
    assert_equal "structural_relational", data.fetch("comparison_mode")
    assert_equal true, data.fetch("allow_forgery_protection")
    assert_equal "Rails.application.call(env)", data.fetch("entry_point")

    assert_equal 302, data.dig("unauth", "status")
    assert_equal 401, data.dig("read_only_post", "status")
    assert_equal 422, data.dig("cross_site_post", "status")
    assert_equal 201, data.dig("post_create", "status")
    assert_equal 200, data.dig("get_index", "status")

    db = data.fetch("db_effects")
    assert_equal 0, db.fetch("column_count_before")
    assert_equal 1, db.fetch("column_count_after")
    assert_equal "In Review", db.dig("created_column", "name")
    assert_equal 1, db.dig("created_column", "position")
    assert_equal "2020-01-01T00:00:00.000000Z", db.fetch("board_updated_before")
    assert_equal true, db.fetch("board_touched")
    assert_equal true, db.fetch("board_update_sql_seen")

    post_body = data.dig("post_create", "body")
    get_body = data.dig("get_index", "body")
    assert_equal 1, get_body.size
    assert_equal post_body.fetch("id"), get_body.first.fetch("id")
    assert_equal "In Review", get_body.first.fetch("name")
    assert_equal({ "name" => "Blue", "value" => "var(--color-card-default)" }, get_body.first.fetch("color"))
    assert_equal post_body.fetch("created_at"), get_body.first.fetch("created_at")
    assert_equal post_body.fetch("cards_url"), get_body.first.fetch("cards_url")

    canonical = data.fetch("canonical")
    assert_equal "<column_1_id>", canonical.dig("post_body", "id")
    assert_equal "<column_1_id>", canonical.dig("db_created_column", "id")
    assert_equal "<account_id>", canonical.dig("db_created_column", "account_id")
    assert_equal "<board_id>", canonical.dig("db_created_column", "board_id")
    assert_equal "/1/boards/<board_id>/columns/<column_1_id>.json", canonical.fetch("post_location")
    assert_equal "http://example.org/1/boards/<board_id>/columns/<column_1_id>/cards", canonical.dig("post_body", "cards_url")
    assert_equal true, canonical.fetch("board_touched_strict")
    assert_equal [canonical.fetch("post_body")], canonical.fetch("get_body")

    post_sql = data.fetch("sql_post").map { |entry| entry.fetch("sql") }
    get_sql = data.fetch("sql_get").map { |entry| entry.fetch("sql") }
    assert_equal 14, post_sql.size
    assert_equal 9, get_sql.size
    assert post_sql.any? { |sql| sql.include?('INSERT INTO "columns"') && sql.include?('RETURNING "id"') }
    assert post_sql.any? { |sql| sql.include?('UPDATE "boards" SET "updated_at" = ?') }
    assert post_sql.any? { |sql| sql.include?("COMMIT TRANSACTION") }
  end
end
