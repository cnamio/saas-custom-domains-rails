# This file is the source Rails uses to define the schema when running `bin/rails db:schema:load`.
# It matches db/migrate/20261205000000_create_custom_domains.rb.

ActiveRecord::Schema[8.0].define(version: 2026_12_05_000000) do
  create_table "custom_domains", force: :cascade do |t|
    t.string "domain", null: false
    t.string "customer_id", null: false
    t.string "status", default: "pending", null: false
    t.string "job_id"
    t.string "health"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["customer_id"], name: "index_custom_domains_on_customer_id"
    t.index ["domain"], name: "index_custom_domains_on_domain", unique: true
    t.index ["job_id"], name: "index_custom_domains_on_job_id"
  end

  create_table "processed_events", force: :cascade do |t|
    t.string "event_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["event_id"], name: "index_processed_events_on_event_id", unique: true
  end
end
