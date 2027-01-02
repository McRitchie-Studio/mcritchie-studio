# The invoice half of the satellite QuickBooks window (Alex McRitchie,
# 2026-12-31: the app may create invoices, "but dont send them"):
# AppCredential gains the qbo-invoice purpose, and every invoice a satellite
# asks for is one quickbooks_invoice_requests row, written BEFORE Intuit is
# called, so a retry of the same request id never makes a second invoice
# (Quickbooks::InvoiceCreation).
class CreateQuickbooksInvoiceRequests < ActiveRecord::Migration[8.1]
  CHECK = "app_credentials_purpose_known"

  def up
    remove_check_constraint :app_credentials, name: CHECK
    # Written as Postgres prints it back, so db/schema.rb is load-stable
    # (test/integration/db_baseline_mark_test.rb).
    add_check_constraint :app_credentials, "purpose::text = ANY (ARRAY['agent-chat'::character varying::text, 'qbo-read'::character varying::text, 'qbo-invoice'::character varying::text])", name: CHECK

    create_table :quickbooks_invoice_requests do |t|
      t.string :app_slug, null: false
      t.string :request_id, null: false
      t.string :realm_id, null: false
      t.string :customer_id, null: false
      t.decimal :amount, precision: 12, scale: 2, null: false
      t.decimal :percent, precision: 7, scale: 4
      t.decimal :contract_price, precision: 12, scale: 2
      t.string :description, null: false
      t.string :asked_by, null: false
      t.string :status, null: false, default: "asked"
      t.integer :attempt, null: false, default: 0
      t.string :doc_number
      t.jsonb :payload
      t.datetime :claimed_until
      t.string :qbo_invoice_id
      t.string :customer_name
      t.date :txn_date
      t.decimal :total, precision: 12, scale: 2
      t.decimal :balance, precision: 12, scale: 2
      t.string :intuit_tid
      t.string :error_message
      t.timestamps
      t.index [ :app_slug, :request_id ], unique: true
      t.index [ :realm_id, :qbo_invoice_id ], unique: true, where: "(qbo_invoice_id IS NOT NULL)", name: "index_quickbooks_invoice_requests_on_invoice"
      t.check_constraint "status::text = ANY (ARRAY['asked'::character varying::text, 'sent'::character varying::text, 'created'::character varying::text, 'refused'::character varying::text])",
                         name: "quickbooks_invoice_requests_status_known"
    end
  end

  # A sent or created row is the only record that an invoice may exist: without
  # it a retry makes a second one. To stop invoices, revoke the credential.
  def down
    if connection.select_value("SELECT 1 FROM quickbooks_invoice_requests WHERE status IN ('sent', 'created') LIMIT 1")
      raise ActiveRecord::IrreversibleMigration, "invoices were asked of QuickBooks; revoke the qbo-invoice credential instead"
    end

    drop_table :quickbooks_invoice_requests
    remove_check_constraint :app_credentials, name: CHECK
    # The old check refuses a qbo-invoice row, and the old code cannot use one.
    execute "DELETE FROM app_credentials WHERE purpose = 'qbo-invoice'"
    add_check_constraint :app_credentials, "purpose::text = ANY (ARRAY['agent-chat'::character varying::text, 'qbo-read'::character varying::text])", name: CHECK
  end
end
