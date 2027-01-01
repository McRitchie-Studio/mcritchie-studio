# The forms chat (epic cw-forms-chat, piece 4): one row per form a person sends
# the bot in a one-to-one Teams chat. It is the state the chat keeps between
# turns: the form's fields as code read them, the questions asked, the answers
# given and by whom, and where the filled copy was filed.
#
# `state` holds the plan (the values written, which are company facts) and the
# person's answers, so the model encrypts it (FormThread). `extraction` is the
# form's own words and field addresses: untrusted text, never company facts.
class CreateFormThreads < ActiveRecord::Migration[8.1]
  def change
    create_table :form_threads do |t|
      t.string :channel, null: false
      t.string :channel_ref, null: false
      t.references :person, null: false, foreign_key: { to_table: :agent_people }
      t.references :source_message, null: false, foreign_key: { to_table: :agent_messages }
      t.bigint :last_message_id
      t.string :status, null: false, default: "planning"
      t.string :closed_reason
      t.string :filename, null: false
      t.string :blob_key, null: false
      t.string :form_sha256, null: false
      t.jsonb :extraction, null: false, default: {}
      t.text :state
      t.integer :turns, null: false, default: 0
      t.string :drive_file_id
      t.string :drive_link
      t.datetime :filed_at
      t.timestamps
      t.index [ :channel, :channel_ref, :person_id, :status ], name: "index_form_threads_on_chat_and_status"
    end
    # FormThread::STATUSES, frozen here; test/models/form_thread_test.rb pins the two together.
    add_check_constraint :form_threads, "status IN ('planning', 'asking', 'filed', 'closed')", name: "form_threads_status_known"
  end
end
