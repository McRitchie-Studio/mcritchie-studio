require "test_helper"
require_relative "../../support/forms_chat_fixtures"

# [unit] The sender rule for the forms chat (AgentMessages::Answerers#forms_row?,
# its SQL twin, and AgentMessages::FormFlow#turn): a sender listed in the
# ENVIRONMENT is answered for a form in a one-to-one Teams chat and for nothing
# else, and every other non-owner stays held.
class AgentMessagesFormSenderRuleTest < ActiveSupport::TestCase
  include TeamsFixtures
  include FormsChatFixtures

  def answerers = AgentMessages::Answerers.current
  def skipped(row) = row.envelope["files_skipped"]
  def claimable = AgentMessage.claimable(soul: %w[alex avi mason turf_monster], channel: nil)

  test "[unit] the shipped config names no person, folder or mailbox: each id is an environment name" do
    forms = answerers.forms

    assert_equal %w[FORMS_CHAT_SENDERS FORMS_CHAT_FACTS_SUBJECT FORMS_CHAT_DRIVE_FOLDER FORMS_CHAT_DRIVE_SUBJECT],
                 forms.to_h.values_at(:senders_env, :facts_subject_env, :drive_folder_env, :drive_subject_env)
    assert_equal [ "teams", "office_admin", %w[ordinary sensitive], "legal-name" ],
                 [ forms.channel, forms.audience, forms.sensitivities, forms.applicant_key ]
    text = File.read(AgentMessages::Answerers::PATH)
    assert_no_match(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i, text, "no Entra object id in the repository")
    assert_no_match(/@[a-z0-9-]+\.(llc|com|studio|industries)\b/i, text, "no mailbox in the repository")
  end

  test "[unit] the listed sender's form in a one-to-one chat is answered: stored received, fetched, marked, and claimable" do
    calls = []
    row = forms_ingest(calls: calls).call(upload_activity)

    assert_equal [ "received", "alex", "public" ], [ row.status, row.soul_slug, row.person.role ]
    assert_equal 1, calls.size, "her file is fetched"
    assert row.attachments.attached?
    assert row.envelope["form_thread"].present?
    assert answerers.forms_row?(row)
    assert answerers.allowed?(row.person, message: row)
    assert_not answerers.allowed?(row.person), "her role alone is still not answered"
    assert_includes claimable, row
    assert_nil row.events.find_by(kind: "held")
  end

  test "[unit] her message with no form in play stays held, and its file is never fetched" do
    calls = []
    text = forms_ingest(calls: calls).call(chat_activity("what is building?", id: "1761900005001"))
    picture = forms_ingest(calls: calls).call(teams_file_activity(teams_file("photo.png", id: "P1"), id: "1761900005002",
                                                                 from_aad: ADMIN_AAD, from_name: "Pat Office"))

    [ text, picture ].each do |row|
      assert_equal "held", row.status
      assert_nil row.envelope["form_thread"]
      assert_not_includes claimable, row
      assert_match(/sender's role \(public\) is not answered/, row.events.find_by!(kind: "held").detail["reason"])
    end
    assert_equal [ { "filename" => "photo.png", "reason" => AgentMessages::TeamsFiles::HELD } ], skipped(picture)
    assert_empty calls
    assert_equal 0, FormThread.count
  end

  test "[unit] in a channel or a group chat she is held, form or no form" do
    calls = []
    in_channel = forms_ingest(calls: calls).call(teams_activity(text: "fill this", id: "1761900005010", from_aad: ADMIN_AAD, mention_bot: true,
                                                                attachments: [ teams_file("supplier form.xlsx") ]))
    in_group = forms_ingest(calls: calls).call(teams_activity(text: "fill this", id: "1761900005011", from_aad: ADMIN_AAD, mention_bot: true,
                                                              channel: "19:group-chat-1@thread.v2", conversation_type: "groupChat",
                                                              attachments: [ teams_file("supplier form.xlsx") ]))

    [ in_channel, in_group ].each do |row|
      assert_equal "held", row.status
      assert_nil row.envelope["form_thread"]
      assert_not_includes claimable, row
    end
    assert_empty calls
    assert_equal 0, FormThread.count
  end

  test "[unit] a sender who is not listed is held with the same form, and the file is not fetched" do
    calls = []
    row = forms_ingest(calls: calls).call(upload_activity(from: STRANGER_AAD, from_name: "Sam Stranger"))

    assert_equal "held", row.status
    assert_empty calls
    assert_equal [ { "filename" => "supplier form.xlsx", "reason" => AgentMessages::TeamsFiles::HELD } ], skipped(row)
    assert_not_includes claimable, row
    assert_match(/and a listed forms sender, for a form in a one-to-one Teams chat only/, row.events.find_by!(kind: "held").detail["reason"])
  end

  test "[unit] the mark alone opens nothing: the same row on another medium, from another author, or in a channel is not claimable" do
    listed = forms_ingest.call(upload_activity)
    person = listed.person
    forged = { "conversation_type" => "personal", "form_thread" => listed.envelope["form_thread"] }
    attrs = { soul_slug: "alex", routed_by: "mention", status: "received", content: "x", person: person, author_name: "Pat Office" }
    on_slack = AgentMessage.create!(attrs.merge(channel: "slack", external_id: "D1:1", thread_key: "slack:D1:1", channel_ref: "D1",
                                                author_ref: ADMIN_AAD, envelope: forged))
    by_other = AgentMessage.create!(attrs.merge(channel: "teams", external_id: "x:2", thread_key: "teams:x:2", channel_ref: "x",
                                                author_ref: STRANGER_AAD, envelope: forged))
    in_channel = AgentMessage.create!(attrs.merge(channel: "teams", external_id: "x:3", thread_key: "teams:x:3", channel_ref: "x",
                                                  author_ref: ADMIN_AAD, envelope: forged.merge("conversation_type" => "channel")))
    unmarked = AgentMessage.create!(attrs.merge(channel: "teams", external_id: "x:4", thread_key: "teams:x:4", channel_ref: "x",
                                                author_ref: ADMIN_AAD, envelope: { "conversation_type" => "personal" }))

    [ on_slack, by_other, in_channel, unmarked ].each do |row|
      assert_not answerers.forms_row?(row), row.external_id
      assert_not_includes claimable, row
    end
    assert_includes claimable, listed
  end

  test "[unit] the sender list is read from the environment each time, and a value that is not an Entra id lists nobody" do
    row = forms_ingest.call(upload_activity)
    assert_includes claimable, row

    ENV["FORMS_CHAT_SENDERS"] = "#{STRANGER_AAD}, not-an-id, '; DROP TABLE agent_messages; --"
    assert_equal [ STRANGER_AAD ], answerers.forms.senders
    assert_not_includes claimable, row.reload, "taken off the list, her waiting row is no longer handed out"
    assert_not answerers.forms_row?(row)

    ENV["FORMS_CHAT_SENDERS"] = "  "
    assert_empty answerers.forms.senders
    assert_nothing_raised { claimable.to_a }

    ENV["FORMS_CHAT_SENDERS"] = ADMIN_AAD.upcase
    assert_includes claimable, row, "an id is matched without regard to case"
  end

  test "[unit] the flow is off until its values are set: she is held, and the owner's upload is an ordinary chat message" do
    ENV.delete("FORMS_CHAT_DRIVE_FOLDER")
    assert_equal [ "FORMS_CHAT_DRIVE_FOLDER" ], answerers.forms.missing

    hers = forms_ingest.call(upload_activity)
    his = forms_ingest.call(upload_activity(id: "1761900005020", from: OWNER_AAD, from_name: "Alex McRitchie"))

    assert_equal "held", hers.status
    assert_equal [ "received", nil ], [ his.status, his.envelope["form_thread"] ]
    assert_equal 0, FormThread.count
  end

  test "[unit] Alex McRitchie is the first tester: his own upload starts the same flow, by his role" do
    row = forms_ingest.call(upload_activity(from: OWNER_AAD, from_name: "Alex McRitchie"))

    assert_equal [ "received", @owner.id ], [ row.status, row.person_id ]
    assert_equal thread.id, row.envelope["form_thread"]
    assert_equal @owner, thread.person
    assert_not answerers.forms_row?(row), "he is answered as the owner, not by the forms exception"
  end

  test "[unit] her reply to an open form is one row for the form, whatever name it opens with; the owner still reaches a soul by name" do
    upload = forms_ingest.call(upload_activity)
    run_turn(upload, plan_json(**FIRST_PLAN))

    named = forms_ingest.call(chat_activity("Avi, the email is pat@example.test", id: "1761900005030"))
    everyone = forms_ingest.call(chat_activity("Everyone, no 1099", id: "1761900005031"))

    [ named, everyone ].each do |row|
      assert_equal [ "alex", "received", thread.id ], [ row.soul_slug, row.status, row.envelope["form_thread"] ]
      assert_nil row.envelope[AgentMessage::FAN_KEY], "no fan-out"
    end
    assert_equal 3, AgentMessage.where(channel: "teams").count, "one row per message"
    assert_equal [ "Avi, the email is pat@example.test", "Everyone, no 1099" ], thread.answers.map { |answer| answer["text"] }

    his_form = forms_ingest.call(upload_activity(id: "1761900005040", from: OWNER_AAD, from_name: "Alex McRitchie"))
    assert his_form.envelope["form_thread"].present?
    to_avi = forms_ingest.call(chat_activity("Avi, is the release green?", id: "1761900005041", from: OWNER_AAD, from_name: "Alex McRitchie"))
    assert_equal [ "avi", "name", nil ], [ to_avi.soul_slug, to_avi.routed_by, to_avi.envelope["form_thread"] ]
  end

  test "[unit] a form row's worker context is the prompt and nothing of the sender's memory; the grant gives no role, tool or soul" do
    row = forms_ingest.call(upload_activity)
    AgentMessage.claim!(soul: "alex", worker: "w1", channel: "teams")

    context = AgentMessages::FormFlow.new.context_for(row.reload)
    assert_equal %w[form], context.keys
    assert_equal %w[prompt run thread], context["form"].keys.sort
    assert_equal "public", row.person.reload.role
    assert_nil AgentMessages::FormFlow.new.context_for(AgentMessage.new(channel: "teams", envelope: { "conversation_type" => "personal" }))
  end

  test "[unit] a malformed forms block is refused at load, not read as open" do
    good = { "channel" => "teams", "senders_env" => "FORMS_CHAT_SENDERS", "facts_subject_env" => "FORMS_CHAT_FACTS_SUBJECT",
             "drive_folder_env" => "FORMS_CHAT_DRIVE_FOLDER", "drive_subject_env" => "FORMS_CHAT_DRIVE_SUBJECT",
             "audience" => "office_admin", "sensitivities" => [ "ordinary" ], "applicant_key" => "legal-name" }
    assert AgentMessages::Answerers.new([ "owner" ], forms: good).forms

    [ good.merge("channel" => "slack"), good.merge("senders_env" => ADMIN_AAD), good.merge("sensitivities" => []),
      good.merge("sensitivities" => [ "everything" ]), good.merge("audience" => ""), good.merge("applicant_key" => "Legal Name"),
      good.except("drive_folder_env"), "everyone" ].each do |bad|
      assert_raises(AgentMessages::Answerers::Invalid, bad.inspect) { AgentMessages::Answerers.new([ "owner" ], forms: bad) }
    end
    assert_nil AgentMessages::Answerers.new([ "owner" ]).forms, "no block: no forms sender is answered"
    assert_nil AgentMessages::FormFlow.new(answerers: AgentMessages::Answerers.new([ "owner" ])).turn({}, @owner)
  end

  test "[unit] a subject, folder or address that is not shaped like one counts as unset" do
    forms = answerers.forms
    { "FORMS_CHAT_FACTS_SUBJECT" => [ "example-fabrication", "planet/earth", "company/Bad Slug" ],
      "FORMS_CHAT_DRIVE_FOLDER" => [ "short", "has spaces in the id" ], "FORMS_CHAT_DRIVE_SUBJECT" => [ "not-an-address" ] }.each do |name, values|
      values.each do |value|
        ENV[name] = value
        assert_equal [ name ], forms.missing, "#{name}=#{value}"
      end
      ENV[name] = ENVS[name]
    end
    assert forms.ready?
  end
end
