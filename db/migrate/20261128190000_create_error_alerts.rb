# Error alerts from every studio-engine app (Studio::ErrorAlerts, POST
# /api/v1/error_alerts) and from the hub's hourly front-door probe
# (FrontDoorProbeJob). One row per app per alert_fingerprint: a repeat bumps
# `occurrences` and `last_seen_at`, and the Discord post goes out at most once an
# hour per row (`last_posted_at`). The row is what /admin/error_alerts/:id
# explains in words.
class CreateErrorAlerts < ActiveRecord::Migration[8.1]
  def change
    create_table :error_alerts do |t|
      t.string :app_slug, null: false
      t.string :alert_fingerprint, null: false
      t.string :kind, null: false
      t.string :category, null: false
      t.string :error_class, null: false
      t.text :message
      t.jsonb :backtrace, null: false, default: []
      t.jsonb :context, null: false, default: {}
      t.jsonb :mail_transport
      t.string :engine_version
      t.string :environment
      # The ErrorLog row in the app's OWN database (its slug there), not a hub key.
      t.string :source_error_log
      t.integer :occurrences, null: false, default: 0
      t.integer :hour_occurrences, null: false, default: 0
      t.datetime :hour_started_at
      t.datetime :first_seen_at, null: false
      t.datetime :last_seen_at, null: false
      t.datetime :last_posted_at
      t.integer :posts_count, null: false, default: 0
      t.string :last_post_error
      t.timestamps
    end
    add_index :error_alerts, %i[app_slug alert_fingerprint], unique: true
    add_index :error_alerts, :last_seen_at
  end
end
