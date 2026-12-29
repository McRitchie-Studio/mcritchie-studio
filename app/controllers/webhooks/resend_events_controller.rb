module Webhooks
  # POST /webhooks/resend/events — Resend's delivery and engagement webhooks
  # (svix-signed), the source of the email analytics' delivered, bounced and
  # complained numbers (task email-event-log-webhooks).
  #
  # Resend sends every event on the account here, sign-in and receipt emails
  # included. A broadcast email has a delivery row, found by the Resend id the
  # sender stored (BroadcastDelivery#provider_message_id), and every event on it
  # is logged. Any other hub email has a send record (Studio::EmailDelivery,
  # whose provider_message_id the engine stores since 0.150.0); only a bounce on
  # it is kept, as bounced_at (task track-sign-in-email-bounces). Anything else
  # is acknowledged and dropped. A permanent bounce or a spam complaint takes
  # the broadcast contact off the list at once: mailing either again is what
  # gets a sender suspended.
  class ResendEventsController < ActionController::Base
    include Webhooks::SvixSignature
    skip_before_action :verify_authenticity_token

    KINDS = {
      "email.sent" => "sent",
      "email.delivered" => "delivered",
      "email.delivery_delayed" => "delivery_delayed",
      "email.bounced" => "bounced",
      "email.complained" => "complained",
      "email.opened" => "opened",
      "email.clicked" => "clicked"
    }.freeze

    def create
      return head :unauthorized unless valid_svix_signature?(ENV["RESEND_EVENTS_WEBHOOK_SECRET"])

      payload = JSON.parse(request.raw_post)
      kind = KINDS[payload["type"]]
      data = payload["data"].is_a?(Hash) ? payload["data"] : {}
      delivery = kind && data["email_id"].present? && BroadcastDelivery.find_by(provider_message_id: data["email_id"])
      if delivery
        record(delivery, kind, payload, data)
      elsif kind == "bounced" && data["email_id"].present?
        record_send_bounce(data["email_id"], payload)
      end
      head :ok
    rescue JSON::ParserError
      head :bad_request
    rescue StandardError => e
      # Record it, then fail the request so Resend retries the event.
      ErrorLog.capture!(e)
      raise
    end

    private

    def record(delivery, kind, payload, data)
      details = event_details(kind, data)
      delivery.record_event!(
        kind: kind, source: "resend",
        at: parse_time(payload["created_at"]) || Time.current,
        provider_event_id: request.headers["svix-id"],
        link_key: nil,
        machine: machine?(kind, data, delivery),
        data: details
      )
      # Also on a redelivery: if the first attempt logged the event but failed
      # to unsubscribe, Resend's retry must still take the contact off the list.
      if kind == "complained"
        delivery.contact.unsubscribe!(reason: "complained")
      elsif kind == "bounced" && details["bounce_kind"] == "hard"
        delivery.contact.unsubscribe!(reason: "bounced")
      end
    end

    # A sign-in or other transactional send record: stamp the first bounce only,
    # so a redelivered event changes nothing.
    def record_send_bounce(email_id, payload)
      return unless Studio::EmailDelivery.provider_message_id?

      row = Studio::EmailDelivery.find_by(provider_message_id: email_id)
      return if row.nil? || row.bounced_at.present?

      row.update!(bounced_at: parse_time(payload["created_at"]) || Time.current)
    end

    def event_details(kind, data)
      case kind
      when "bounced"
        bounce = data["bounce"].is_a?(Hash) ? data["bounce"] : {}
        permanent = bounce["type"].to_s.match?(/permanent|hard/i)
        { "bounce_kind" => permanent ? "hard" : "soft", "bounce_type" => bounce["type"],
          "bounce_subtype" => bounce["subType"], "message" => bounce["message"] }.compact
      when "clicked"
        click = data["click"].is_a?(Hash) ? data["click"] : {}
        { "link" => click["link"], "user_agent" => click["userAgent"] }.compact
      else
        {}
      end
    end

    def machine?(kind, data, delivery)
      return false unless kind == "clicked"

      EmailEvents::MachineDetector.machine?(user_agent: data.dig("click", "userAgent"), sent_at: delivery.sent_at,
                                            at: parse_time(data.dig("click", "timestamp")) || Time.current)
    end

    def parse_time(value)
      Time.zone.parse(value.to_s)
    rescue ArgumentError
      nil
    end
  end
end
