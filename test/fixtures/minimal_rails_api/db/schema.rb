ActiveRecord::Schema[8.1].define(version: 1) do
  create_table "access_tokens", force: :cascade do |t|
    t.string "token", null: false
    t.string "permission", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token"], name: "index_access_tokens_on_token", unique: true
  end

  create_table "items", force: :cascade do |t|
    t.string "name", null: false
    t.integer "position", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end
end
