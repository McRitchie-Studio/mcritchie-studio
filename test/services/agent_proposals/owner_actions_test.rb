require "test_helper"

# [unit] Task owner-chat-actions-for-alex: the mint_magic_link operation and the
# magic_link_delivery query (AgentProposals::Operations, ::Queries). The link goes
# only to an owner's own address, never into the posted text or the stored result;
# a non-owner confirmer or a foreign host is refused; the query reports queued,
# sent and failed, with the address masked.
class AgentProposalsOwnerActionsTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  def proposal(role: "owner", email: AgentPerson::OWNER[:email])
    person = AgentPerson.create!(display_name: "Alex McRitchie")
    person.identities.create!(platform: "email", external_id: email) if email
    person.update_columns(role: role)
    go = AgentMessage.create!(channel: "slack", external_id: "C1:#{SecureRandom.hex(4)}", thread_key: "slack:C1:1.0",
                              channel_ref: "C1", guild_id: "T1", author_ref: "U1", author_name: "Alex", person: person,
                              content: "go", soul_slug: "alex", routed_by: "thread", status: "completed")
    AgentProposal.create!(thread_key: "slack:C1:1.0", channel: "slack", guild_id: "T1", channel_ref: "C1",
                          soul_slug: "alex", kind: "operate", capability: "mint_magic_link", params: {},
                          summary: "Mint", status: "confirmed", confirm_message: go, expires_at: 1.day.from_now)
  end

  def mint(p, params = {}) = AgentProposals::Operations.run("mint_magic_link", params, proposal: p, client: nil)

  test "the owner's mint emails his own address and neither the text nor the result carries the link" do
    # Only the link THIS mint made: a magic_link row another test in the shard
    # leaked would make a table-wide .sole raise (it did, studio-engine
    # Consumer CI run 50982133358, shard 2/4).
    before = Studio::Link.where(kind: "magic_link").ids
    text, result = perform_enqueued_jobs { mint(proposal) }
    token = Studio::Link.where(kind: "magic_link").where.not(id: before).sole.token
    assert_equal [ AgentPerson::OWNER[:email] ], ActionMailer::Base.deliveries.sole.to
    refute_includes text, token
    refute_includes result.to_json, token
    assert_equal "mint_magic_link", result["operation"]
    assert_equal "al***@mcritchie.studio", result["to"]
  end

  test "a non-owner confirmer, an address that is not the owner's, or a foreign host mints nothing" do
    before = Studio::Link.where(kind: "magic_link").count
    [ [ proposal(role: "team", email: "amcritchie@gmail.com"), {}, /only the owner's go/ ],
      [ proposal(email: "someone@example.com"), {}, /no owner email address/ ],
      [ proposal(email: "alex@turfmonster.media"), { "app_host" => "turf.monster" }, /only mcritchie\.studio/ ] ].each do |p, params, reason|
      error = assert_raises(AgentProposals::Operations::Refused) { mint(p, params) }
      assert_match reason, error.message
    end
    assert_equal before, Studio::Link.where(kind: "magic_link").count, "a refused mint made a link"
  end

  def delivery_text(email) = AgentProposals::Queries.run("magic_link_delivery", { "email" => email })

  test "the delivery read reports queued, sent and failed, newest first, address masked" do
    assert_equal "mcritchie.studio has sent no sign-in email to ne***@example.com.", delivery_text("new@example.com")
    row = Studio::EmailDelivery.create!(mailer: "UserMailer", action: "magic_link", email_key: "UserMailer#magic_link", to: "a@example.com")
    assert_match(/: queued \(/, delivery_text("A@example.com"))
    row.update!(error: "smtp refused")
    assert_match(/: failed \(/, delivery_text("a@example.com"))
    refute_includes delivery_text("a@example.com"), "smtp refused", "the error text is never posted"
    row.update!(sent: true, sent_at: Time.current, error: nil)
    assert_match(/a\*\*\*@example\.com: sent \(/, delivery_text("a@example.com"))
    Studio::EmailDelivery.create!(mailer: "UserMailer", action: "welcome", email_key: "UserMailer#welcome", to: "a@example.com")
    assert_match(/: sent \(/, delivery_text("a@example.com"), "only sign-in emails count")
    refute_includes delivery_text("a@example.com"), "not tracked", "bounces are tracked now"
  end

  test "the delivery read reports bounced over sent once Resend reported a bounce" do
    row = Studio::EmailDelivery.create!(mailer: "UserMailer", action: "magic_link", email_key: "UserMailer#magic_link",
                                        to: "b@example.com", sent: true, sent_at: 2.minutes.ago, provider_message_id: "re_b")
    assert_match(/: sent \(/, delivery_text("b@example.com"))
    row.update!(bounced_at: Time.zone.parse("2026-12-28 19:00 UTC"))
    assert_equal "mcritchie.studio's last sign-in email to b***@example.com: bounced (2026-12-28 12:00 MST, delivery #{row.id}).",
                 delivery_text("b@example.com")
  end
end
