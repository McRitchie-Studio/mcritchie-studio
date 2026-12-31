# Tooling sessions (Alex McRitchie's ruling of 2026-12-30): no app holds a static
# tool secret. A soul's root key mints a one-hour session for one registered tool
# (config/tools.yml), and the app the tool calls checks it at the hub.
#
# - tool_root_keys: one row per root key. Only the SHA-256 digest is stored.
# - agent_sessions gains the `tool` tier's columns (tool, tool_scope, tool_app, tool_caller) and
#   the root key that minted the row, so a rotation can revoke what the key minted.
# - tool_session_uses: one row per check an app makes (POST /api/v1/tool_sessions/verify).
class CreateToolingSessions < ActiveRecord::Migration[8.1]
  def change
    create_table :tool_root_keys do |t|
      t.string :soul, null: false
      t.string :key_digest, null: false
      t.datetime :rotated_at
      t.datetime :revoked_at
      t.string :revoked_by
      t.timestamps
      t.index :key_digest, unique: true
      t.index [ :soul, :revoked_at ]
    end

    change_table :agent_sessions do |t|
      t.string :tool
      t.string :tool_scope
      t.string :tool_app
      t.string :tool_caller
      t.references :tool_root_key, foreign_key: { on_delete: :nullify }
    end

    create_table :tool_session_uses do |t|
      t.string :agent_session_slug
      t.string :app
      t.string :endpoint
      t.string :outcome, null: false
      t.datetime :created_at, null: false
      t.index [ :agent_session_slug, :created_at ]
    end
    add_foreign_key :tool_session_uses, :agent_sessions, column: :agent_session_slug, primary_key: :slug,
                                                         on_update: :cascade, on_delete: :cascade
  end
end
