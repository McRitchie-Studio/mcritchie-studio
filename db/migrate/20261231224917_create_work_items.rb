# The shared work queue (WorkItem; docs/agents/system/work-queue.md): one row per
# job a Mac may take, its event trail, and the floor alert's kind for a job that
# ran out of attempts. No column holds record text: `pointer` is `<type>:<id>`
# and `result` holds declared numbers and booleans.
class CreateWorkItems < ActiveRecord::Migration[8.1]
  STATUSES = %w[queued claimed done skipped dead dropped].freeze
  OLD_KINDS = %w[dispatcher_silent message_waiting db_backup_missing db_backup_sweep_failed
                 submitted_unclaimed change_build_refused harness_degraded].freeze
  NEW_KINDS = (OLD_KINDS + %w[work_item_dead]).freeze
  CONSTRAINT = "agent_mailbox_incidents_kind_known".freeze

  def up
    create_table :work_items do |t|
      t.string :kind, null: false
      t.string :app, null: false
      t.string :pointer
      t.string :unique_key, null: false
      t.string :schedule
      t.string :requested_by, null: false
      t.string :status, null: false, default: "queued"
      t.integer :priority, null: false, default: 0
      t.datetime :run_after, null: false
      t.datetime :expires_at
      t.integer :attempts, null: false, default: 0
      t.integer :refunds, null: false, default: 0
      t.string :claimed_by
      t.datetime :claimed_at
      t.datetime :lease_expires_at
      t.string :claim_digest
      t.jsonb :result, null: false, default: {}
      t.datetime :finished_at
      t.timestamps
      t.index [ :kind, :unique_key ], unique: true
      t.index [ :priority, :run_after, :id ], order: { priority: :desc }, name: "index_work_items_open",
                                              where: "status IN ('queued', 'claimed')"
      t.index [ :status, :finished_at ]
      t.index [ :kind, :app, :created_at ]
      t.check_constraint in_sql("status", STATUSES), name: "work_items_status_known"
    end
    create_table :work_item_events do |t|
      t.references :work_item, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.string :kind, null: false
      t.string :actor
      t.jsonb :detail, null: false, default: {}
      t.datetime :created_at, null: false
      t.index [ :work_item_id, :id ]
    end
    remove_check_constraint :agent_mailbox_incidents, name: CONSTRAINT
    add_check_constraint :agent_mailbox_incidents, in_sql("kind", NEW_KINDS), name: CONSTRAINT
  end

  def down
    execute "DELETE FROM agent_mailbox_incidents WHERE kind = 'work_item_dead'"
    remove_check_constraint :agent_mailbox_incidents, name: CONSTRAINT
    add_check_constraint :agent_mailbox_incidents, in_sql("kind", OLD_KINDS), name: CONSTRAINT
    drop_table :work_item_events
    drop_table :work_items
  end

  private

  def in_sql(column, values) = "#{column} IN (#{values.map { |v| "'#{v}'" }.join(', ')})"
end
