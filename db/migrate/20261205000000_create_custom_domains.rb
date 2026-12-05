class CreateCustomDomains < ActiveRecord::Migration[8.0]
  def change
    create_table :custom_domains do |t|
      t.string :domain, null: false
      t.string :customer_id, null: false
      t.string :status, null: false, default: "pending"
      t.string :job_id
      t.string :health
      t.timestamps
    end
    add_index :custom_domains, :domain, unique: true
    add_index :custom_domains, :customer_id
    add_index :custom_domains, :job_id

    create_table :processed_events do |t|
      t.string :event_id, null: false
      t.timestamps
    end
    add_index :processed_events, :event_id, unique: true
  end
end
