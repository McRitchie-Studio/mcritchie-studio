# When Resend reported a send record's email bounced (task
# track-sign-in-email-bounces). Webhooks::ResendEventsController stamps it when
# an email.bounced event names a row's provider_message_id (the engine stores
# that id since studio-engine 0.150.0). The hub's own column on the engine's
# table: only the hub receives Resend's webhooks.
#
#   bounced_at  datetime  nullable. NULL until a bounce arrives; rows sent
#                         before provider_message_id existed never match.
class AddBouncedAtToStudioEmailDeliveries < ActiveRecord::Migration[8.1]
  def change
    add_column :studio_email_deliveries, :bounced_at, :datetime
  end
end
