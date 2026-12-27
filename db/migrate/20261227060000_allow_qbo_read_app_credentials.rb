# AppCredential gains the qbo-read purpose: a satellite's read-only window on
# the hub's QuickBooks companies (Api::V1::QuickbooksReadsController).
class AllowQboReadAppCredentials < ActiveRecord::Migration[8.1]
  def up
    remove_check_constraint :app_credentials, name: "app_credentials_purpose_known"
    add_check_constraint :app_credentials, "purpose IN ('agent-chat', 'qbo-read')", name: "app_credentials_purpose_known"
  end

  def down
    remove_check_constraint :app_credentials, name: "app_credentials_purpose_known"
    add_check_constraint :app_credentials, "purpose IN ('agent-chat')", name: "app_credentials_purpose_known"
  end
end
