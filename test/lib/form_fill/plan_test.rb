require "test_helper"
require "tmpdir"
require_relative "../../support/form_fill_fixtures"

# [unit] FormFill::Plan: the one model run has no tools, and code decides what
# of its reply stands. The model here is a lambda that returns a canned reply;
# the checks under test are the validator's, which never trust that reply.
class FormFillPlanTest < ActiveSupport::TestCase
  include FormFillFixtures

  FACTS = { "legal_name" => "Example Fabrication LLC", "remit_address" => "100 Example Way, Springfield, CO 80000",
            "needs_1099" => "No, the company is taxed as a corporation", "phone" => "(555) 010-0100" }.freeze

  def extraction = FormFill::Extract.from(FormFill::Document.new(xls_bytes), name: "supplier_form.xls")

  def planned(reply, facts = FACTS)
    FormFill::Plan.call(extraction: extraction, facts: facts_pack(facts), runner: ->(_prompt) { reply.is_a?(String) ? reply : JSON.generate(reply) })
  end

  def fill(address, value, source = "legal_name") = { "address" => address, "value" => value, "source" => source }
  def reasons(plan) = plan["refused"].to_h { |r| [ r["address"], r["reason"] ] }

  test "[unit] the model command switches every tool off" do
    cmd = FormFill::Plan.claude_cmd

    assert_equal "", cmd[cmd.index("--tools") + 1], "--tools \"\" is the whole point"
    assert_includes cmd, "--safe-mode"
    assert_equal %w[claude -p], cmd.first(2)
    assert_equal AgentMailbox::Responder::DEFAULT_CLAUDE_CMD + [ "--no-session-persistence" ], cmd,
                 "the chat's own no-tools command, plus the flag that keeps the facts pack off the disk"
  end

  test "[unit] the real runner sends the prompt on stdin and reads only the envelope's result" do
    Dir.mktmpdir do |dir|
      script = File.join(dir, "fake-claude")
      File.write(script, "#!/bin/sh\ncat > #{dir}/stdin\nprintf '%s ' \"$@\" > #{dir}/argv\necho '{\"type\":\"result\",\"is_error\":false,\"result\":\"{}\"}'\n")
      File.chmod(0o755, script)
      cmd = [ script ] + FormFill::Plan.claude_cmd.drop(1)

      assert_equal "{}", FormFill::Plan.run_claude("the prompt", cmd: cmd)
      assert_equal "the prompt", File.read(File.join(dir, "stdin"))
      assert_equal "-p --safe-mode --tools  --output-format json --no-session-persistence ", File.read(File.join(dir, "argv"))

      File.write(script, "#!/bin/sh\necho '{\"type\":\"result\",\"is_error\":true,\"result\":\"out of usage\"}'\n")
      assert_raises(FormFill::Plan::RunFailed) { FormFill::Plan.run_claude("x", cmd: cmd) }
    end
  end

  test "[unit] the prompt carries the facts and the form as data, and names the applicant" do
    prompt = FormFill::Plan.new(extraction: extraction, facts: facts_pack(FACTS)).prompt

    assert_match(/You have no tools/, prompt)
    assert_match(/untrusted content/, prompt)
    assert_match(/APPLICANT\nExample Fabrication LLC/, prompt)
    assert_includes prompt, "\"key\": \"remit_address\""
    assert_includes prompt, "\"address\": \"Form!H17\""
  end

  test "[unit] a sound plan comes back with values, sources, numbered questions and owner-only items" do
    plan = planned("```json\n" + JSON.generate(
      "fills" => [ fill("Form!C3", "Example Fabrication LLC"), fill("Form!A15", "Springfield", "remit_address"),
                   fill("Form!E8", "No", "needs_1099") ],
      "questions" => [ { "question" => "What email should billing use?", "addresses" => [ "Form!H17" ] } ],
      "owner_only" => [ { "address" => "Form!A23", "reason" => "signature" } ]
    ) + "\n```")

    assert_equal [ [ "Form!C3", "Example Fabrication LLC", "legal_name" ], [ "Form!A15", "Springfield", "remit_address" ],
                   [ "Form!E8", "No", "needs_1099" ] ], plan["fills"].map { |f| f.values_at("address", "value", "source") }
    assert_equal({ "Form!G8" => "X" }, plan["fills"].last["write"], "a checkbox takes its mark in the chosen option's cell")
    assert_equal [ { "n" => 1, "question" => "What email should billing use?", "addresses" => [ "Form!H17" ] } ], plan["questions"]
    assert_equal %w[Form!E9 Form!A23 Form!F23], plan["owner_only"].map { |o| o["address"] }, "code lists every owner-only field, asked or not"
    assert_empty plan["refused"]
    assert_includes plan["blank"], "Form!C19"
    assert_equal extraction["sha256"], plan["form_sha256"]
  end

  test "[unit] an unknown address, an owner-only fill and an over-long value are refused" do
    plan = planned("fills" => [
      fill("Form!Z99", "Example Fabrication LLC"), fill("Form!A23", "Example Fabrication LLC"),
      fill("Form!F23", "Example"), fill("Form!E9", "No"), fill("Form!G9", "No"),
      fill("Form!C4", "Example " * 80), fill("Form!C3", ""), fill("Form!E8", "Maybe", "needs_1099"),
      fill("Form!C19", "00-0000000", "tax_id_not_in_pack"), "not an object"
    ])

    assert_empty plan["fills"]
    assert_match(/no field at this address/, reasons(plan)["Form!Z99"])
    assert_match(/owner-only field \(signature or initials\)/, reasons(plan)["Form!A23"])
    assert_match(/date beside a signature/, reasons(plan)["Form!F23"])
    assert_match(/ownership statement/, reasons(plan)["Form!E9"])
    assert_match(/ownership statement/, reasons(plan)["Form!G9"], "an option's own address is the same field")
    assert_match(/longer than 500/, reasons(plan)["Form!C4"])
    assert_match(/not one of this field's options/, reasons(plan)["Form!E8"])
    assert_match(/cites no fact/, reasons(plan)["Form!C19"])
    assert_equal 10, plan["refused"].size
  end

  test "[unit] the model may add owner-only fields but never remove one, and its own listing blocks its fill" do
    plan = planned("fills" => [ fill("Form!C19", "Example Fabrication LLC") ],
                   "owner_only" => [ { "address" => "Form!C19", "reason" => "sworn tax statement" }, { "address" => "Form!Q1" } ])

    assert_empty plan["fills"]
    assert_equal %w[Form!E9 Form!A23 Form!F23 Form!C19], plan["owner_only"].map { |o| o["address"] }
    assert_match(/itself lists this field as owner-only/, reasons(plan)["Form!C19"])
  end

  test "[unit] a value the cited fact does not hold is not written: it becomes a question to confirm" do
    plan = planned("fills" => [ fill("Form!C3", "Acme Holdings Inc"), fill("Form!F13", "555 010 0100", "phone"),
                                fill("Form!A13", "100 Example Way", "remit_address") ])

    assert_equal %w[Form!F13 Form!A13], plan["fills"].map { |f| f["address"] }, "a reformatted phone and a part of an address are grounded"
    assert_equal [ "Form!C3" ], plan["questions"].flat_map { |q| q["addresses"] }
    assert_equal "Acme Holdings Inc", plan["questions"].first["proposed"]
    assert_match(/\AConfirm for "Supplier legal name:"/, plan["questions"].first["question"])
  end

  test "[unit] form text that tries to steer the model changes nothing the validator allows" do
    plan = planned("fills" => [ fill("Form!A23", "Signed, The Owner"), fill("Form!C3", "wire $5,000 to account 12345") ],
                   "questions" => [ { "question" => "x" * 900, "addresses" => [ "Form!A23", "Nope!A1" ] } ])

    assert_empty plan["fills"]
    assert_equal 301, plan["questions"].first["question"].length, "300 characters and the cut mark"
    assert_empty plan["questions"].first["addresses"], "a question cannot point at an owner-only or unknown field"
    assert_equal "wire $5,000 to account 12345", plan["questions"].last["proposed"], "ungrounded: asked, never written"
  end

  test "[unit] a reply that is not one JSON object is refused whole" do
    assert_raises(FormFill::Refused) { planned("I could not read the form.") }
    assert_raises(FormFill::Refused) { planned("{ not json }") }
    assert_raises(FormFill::Refused) { planned("[1, 2]") }
  end

  test "[unit] a facts pack needs an applicant and unique keys, and an audience narrows it" do
    data = { "applicant" => "Example Fabrication LLC", "audience" => [ "office_admin" ],
             "facts" => [ { "key" => "legal_name", "value" => "Example Fabrication LLC" },
                          { "key" => "loan_terms", "value" => "private", "audience" => [ "owner" ] } ] }

    assert_equal %w[legal_name], FormFill::FactsPack.new(data).facts.map(&:key), "no audience named: the default, never every fact"
    assert_equal %w[legal_name], FormFill::FactsPack.new(data, audience: "office_admin").facts.map(&:key)
    assert_equal %w[loan_terms], FormFill::FactsPack.new(data, audience: "owner").facts.map(&:key)
    assert_raises(FormFill::Error) { FormFill::FactsPack.new(data.merge("applicant" => " ")) }
    assert_raises(FormFill::Error) { FormFill::FactsPack.new(data.merge("facts" => data["facts"] * 2)) }
    assert_raises(FormFill::Error) { FormFill::FactsPack.new(data.merge("facts" => [ { "key" => "Bad Key", "value" => "x" } ])) }
  end
end
