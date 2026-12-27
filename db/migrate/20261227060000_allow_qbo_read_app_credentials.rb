# AppCredential gains the qbo-read purpose: a satellite's read-only window on
# the hub's QuickBooks companies (Api::V1::QuickbooksReadsController).
class AllowQboReadAppCredentials < ActiveRecord::Migration[8.1]
  def up
    remove_check_constraint :app_credentials, name: "app_credentials_purpose_known"
    # Written as Postgres prints it back, so db/schema.rb is load-stable
    # (test/integration/db_baseline_mark_test.rb).
    add_check_constraint :app_credentials, "purpose::text = ANY (ARRAY['agent-chat'::character varying::text, 'qbo-read'::character varying::text])", name: "app_credentials_purpose_known"
  end

  def down
    remove_check_constraint :app_credentials, name: "app_credentials_purpose_known"
    add_check_constraint :app_credentials, "purpose IN ('agent-chat')", name: "app_credentials_purpose_known"
  end
end
