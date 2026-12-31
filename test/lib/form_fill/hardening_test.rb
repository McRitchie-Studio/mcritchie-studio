require "test_helper"
require_relative "../../support/form_fill_fixtures"
require_relative "../../support/form_fill_stall_fixtures"

# [unit] The hardening the engine took before it sat behind a chat (epic
# cw-forms-chat, piece 7): the three file shapes that stalled the reader are
# refused inside a time and memory bound, the two owner-only gaps are closed,
# `--out` cannot overwrite a file the step reads, the plan run leaves no
# transcript, and a facts pack always has an audience.
class FormFillHardeningTest < ActiveSupport::TestCase
  include FormFillFixtures
  include FormFillStallFixtures

  # Seconds a refusal may take and megabytes the process may grow by. Unbounded,
  # each fixture below costs from several seconds to minutes, and from 250 MB to
  # gigabytes (measured on the reader as it shipped).
  SECONDS = 4
  MEGABYTES = 120

  def resident_megabytes = `ps -o rss= -p #{Process.pid}`.to_i / 1024.0

  # Runs the block, which must refuse; returns the refusal's message.
  def assert_refused_in_bounds
    GC.start
    before = resident_megabytes
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    error = assert_raises(FormFill::Unsupported) { yield }
    took = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    grew = resident_megabytes - before

    assert_operator took, :<, SECONDS, "refused, but only after #{took.round(2)}s"
    assert_operator grew, :<, MEGABYTES, "refused, but only after the process grew by #{grew.round}MB"
    error.message
  end

  test "[unit] a Compound File whose streams share one sector chain is refused before the chain is read twice" do
    bytes = shared_chain_ole(streams: 900, data_bytes: 1024 * 1024) # unbounded: 900 copies of 1 MB
    GC.start

    assert_match(/share a sector/, assert_refused_in_bounds { FormFill::Document.new(bytes) })
  end

  test "[unit] a Compound File with more directory entries than a workbook holds is refused" do
    bytes = shared_chain_ole(streams: FormFill::Limits::MAX_STREAMS + 8, data_bytes: 4096)

    assert_match(/directory entries/, assert_refused_in_bounds { FormFill::Document.new(bytes) })
  end

  test "[unit] a run of empty id-0 records is read in one pass and refused, not rescanned at each record" do
    bytes = id_zero_xls(xls_bytes, zeros: 3 * 1024 * 1024) # unbounded: 750,000 scans of up to 3 MB

    assert_match(/more than #{FormFill::Limits::MAX_RECORDS} records/, assert_refused_in_bounds { FormFill::Document.new(bytes) })
  end

  test "[unit] zero padding after the last sheet is still not a record" do
    ole = FormFill::Ole.new(xls_bytes)
    stream = ole.stream("Workbook")
    padded = ole.replace("Workbook", stream + ("\0".b * 70_000)).to_bytes

    assert_equal FormFill::Xls.records(stream).size, FormFill::Xls.records(stream + ("\0".b * 70_000)).size
    assert_equal FormFill::Document.new(xls_bytes).fields, FormFill::Document.new(padded).fields
  end

  test "[unit] one merged range over a whole sheet is refused, in an .xls and in an .xlsx" do
    xls = huge_merge_xls(xls_bytes)
    xlsx = huge_merge_xlsx

    assert_match(/merges more cells than a form does/, assert_refused_in_bounds { FormFill::Document.new(xls).fields })
    assert_match(/merges more cells than a form does/, assert_refused_in_bounds { FormFill::Document.new(xlsx).fields })
  end

  test "[unit] merged ranges and cells are counted per sheet, and an ordinary form is far inside every bound" do
    sheet = FormFill::Grid::Sheet.new("Form")
    sheet.add_merge(0, 0, 9, 9)
    assert_equal [ 0, 0, 9, 9 ], sheet.merge_at(4, 4)
    assert_nil sheet.merge_at(10, 0)
    assert_raises(FormFill::Unsupported) { 3.times { |i| sheet.add_merge(100 + i * 300, 0, 399 + i * 300, 255) } }

    assert_operator FormFill::Document.new(xls_bytes).fields.size, :<, 50
    assert_operator FormFill::Document.new(xlsx_bytes).fields.size, :<, 50
  end

  test "[unit] a read that runs past its deadline is refused cleanly, and the deadline does not leak" do
    error = assert_raises(FormFill::Unsupported) do
      FormFill::Limits.guard(-1) { FormFill::Extract.bytes(xls_bytes, name: "form.xls") }
    end

    assert_match(/took too long to read/, error.message)
    assert_nil Thread.current[FormFill::Limits::KEY]
    assert_equal "xls", FormFill::Extract.bytes(xls_bytes, name: "form.xls")["format"], "the next read has its own deadline"
  end

  # ---- owner-only gaps ----

  SIGNATURE_BEHIND_ALIAS = "<w:p>#{FormFillFixtures.words('Authorized Signature: ')}<w:sdt><w:sdtPr><w:alias w:val=\"Vendor rep\"/>" \
                           "<w:tag w:val=\"Text7\"/><w:text/></w:sdtPr>#{FormFillFixtures::PLACEHOLDER}</w:sdt></w:p>".freeze

  test "[unit] a signature line behind a content-control alias is owner-only and is never filled" do
    bytes = docx_bytes(SIGNATURE_BEHIND_ALIAS + FormFillFixtures.para("Date: ________"))
    field = FormFill::Document.new(bytes).fields.find { |f| f["address"] == "sdt:1" }

    assert_equal [ "Vendor rep", "signature", "signature or initials" ], [ field["label"], field["kind"], field["owner_only"] ]
    assert_equal "Authorized Signature:", field["context"]["printed"], "the planner reads the printed words too"
    date = FormFill::Document.new(bytes).fields.find { |f| f["kind"] == "date" }
    assert_equal "date beside a signature", date["owner_only"]

    extraction = FormFill::Extract.bytes(bytes, name: "form.docx")
    reply = JSON.generate("fills" => [ { "address" => "sdt:1", "value" => "Example Fabrication LLC", "source" => "legal_name" } ])
    plan = FormFill::Plan.call(extraction: extraction, facts: facts_pack, runner: ->(_prompt) { reply })
    assert_empty plan["fills"]
    assert_match(/owner-only/, plan["refused"].sole["reason"])
  end

  test "[unit] an alias that names an ordinary field keeps it fillable" do
    bytes = docx_bytes("<w:p>#{FormFillFixtures.words('Supplier name: ')}<w:sdt><w:sdtPr><w:alias w:val=\"Vendor\"/><w:text/></w:sdtPr>" \
                       "#{FormFillFixtures::PLACEHOLDER}</w:sdt></w:p>")
    field = FormFill::Document.new(bytes).fields.sole

    assert_equal [ "Vendor", "text", nil ], [ field["label"], field["kind"], field["owner_only"] ]
  end

  test "[unit] an 'I agree' box is owner-only: by its question, by its option label, in Word and in a spreadsheet" do
    agree = "agreement or acknowledgement"
    assert_equal agree, FormFill::Classify.owner_only("I agree to the terms above")
    assert_equal agree, FormFill::Classify.owner_only("We accept the purchase terms")
    assert_equal agree, FormFill::Classify.owner_only("Supplier agrees to the Terms and Conditions")
    assert_equal agree, FormFill::Classify.owner_only("Acknowledgement")
    assert_nil FormFill::Classify.owner_only("Payment terms:"), "an ordinary field that says terms"
    assert_nil FormFill::Classify.owner_only("Agreement number")

    word = docx_bytes("<w:p>#{FormFillFixtures::CHECKBOX}#{FormFillFixtures.words(' I agree')}</w:p>")
    assert_equal agree, FormFill::Document.new(word).fields.sole["owner_only"]

    package = Axlsx::Package.new
    box = package.workbook.styles.add_style(border: { style: :thin, color: "000000" })
    package.workbook.add_worksheet(name: "Form") { |sheet| sheet.add_row [ nil, "I agree to the supplier code of conduct" ], style: [ box, nil ] }
    field = FormFill::Document.new(package.to_stream.read).fields.sole
    assert_equal [ "checkbox", agree ], [ field["kind"], field["owner_only"] ]

    reply = JSON.generate("fills" => [ { "address" => field["address"], "value" => "I agree to the supplier code of conduct", "source" => "legal_name" } ])
    extraction = { "fields" => [ field ], "text" => [], "sha256" => "x" }
    assert_empty FormFill::Plan.call(extraction: extraction, facts: facts_pack, runner: ->(_prompt) { reply })["fills"]
  end

  # ---- the command line ----

  def run_cli(*argv)
    out = StringIO.new
    err = StringIO.new
    [ FormFill::Cli.run(argv, out: out, err: err, plan_runner: ->(_prompt) { "{}" }), out.string, err.string ]
  end

  test "[unit] extract --out refuses to overwrite the form it reads, by path or by link" do
    Dir.mktmpdir do |dir|
      form = File.join(dir, "form.xls")
      File.binwrite(form, xls_bytes)
      link = File.join(dir, "link.json")
      File.symlink(form, link)

      [ form, File.join(dir, ".", "form.xls"), link ].each do |out|
        code, _stdout, stderr = run_cli("extract", form, "--out", out)
        assert_equal 1, code
        assert_match(/--out must not be form\.xls/, stderr)
      end
      assert_equal xls_bytes, File.binread(form), "the form is untouched"

      assert_equal 0, run_cli("extract", form, "--out", File.join(dir, "fields.json")).first
    end
  end

  test "[unit] plan --out refuses to overwrite the fields file or the facts pack" do
    Dir.mktmpdir do |dir|
      fields = File.join(dir, "fields.json")
      File.write(fields, JSON.generate(FormFill::Extract.bytes(xls_bytes, name: "form.xls")))
      pack = File.join(dir, "pack.yml")
      File.write(pack, { "applicant" => "Example Fabrication LLC", "facts" => [ { "key" => "legal_name", "value" => "Example Fabrication LLC" } ] }.to_yaml)

      [ fields, pack ].each do |out|
        code, _stdout, stderr = run_cli("plan", fields, "--facts", pack, "--out", out)
        assert_equal [ 1, true ], [ code, stderr.include?("--out must not be") ]
      end
      assert_equal 0, run_cli("plan", fields, "--facts", pack, "--out", File.join(dir, "plan.json")).first
    end
  end

  # ---- the plan run's transcript ----

  test "[unit] the plan run asks for no saved session, and deletes one a CLI wrote anyway" do
    assert_includes FormFill::Plan.claude_cmd, "--no-session-persistence"

    Dir.mktmpdir do |dir|
      home = File.join(dir, "claude-home")
      project = File.join(home, "projects", "-private-tmp")
      FileUtils.mkdir_p(project)
      session = "0f0e0d0c-1111-4222-8333-444455556666"
      script = File.join(dir, "fake-claude")
      # A CLI that ignores the flag: it saves the prompt (the facts pack) as a transcript.
      File.write(script, "#!/bin/sh\ncat > #{project}/#{session}.jsonl\n" \
                         "echo '{\"type\":\"result\",\"is_error\":false,\"result\":\"{}\",\"session_id\":\"#{session}\"}'\n")
      File.chmod(0o755, script)
      other = File.join(project, "another-session-0000.jsonl")
      File.write(other, "kept")

      FormFill::Plan.run_claude("FACTS legal_name Example Fabrication LLC", cmd: [ script ], claude_home: home)

      assert_not File.exist?(File.join(project, "#{session}.jsonl")), "the transcript holding the facts pack is gone"
      assert_equal "kept", File.read(other), "no other session's transcript is touched"
    end
  end

  test "[unit] forgetting a transcript takes a session id only, never a path" do
    Dir.mktmpdir do |home|
      FileUtils.mkdir_p(File.join(home, "projects", "p"))
      keep = File.join(home, "projects", "p", "keep.jsonl")
      File.write(keep, "x")

      assert_empty AgentMailbox::Transcript.forget("../p/keep", claude_home: home)
      assert_empty AgentMailbox::Transcript.forget("*", claude_home: home)
      assert_empty AgentMailbox::Transcript.forget(nil, claude_home: home)
      assert File.exist?(keep)
    end
  end

  # ---- the default audience ----

  test "[unit] a facts pack always has an audience: the office admin's unless another is named" do
    data = { "applicant" => "Example Fabrication LLC",
             "facts" => [ { "key" => "legal_name", "value" => "Example Fabrication LLC" },
                          { "key" => "loan_terms", "value" => "private", "audience" => [ "owner" ] } ] }

    assert_equal "office_admin", FormFill::FactsPack::DEFAULT_AUDIENCE
    assert_equal [ "office_admin", %w[legal_name] ], FormFill::FactsPack.new(data).then { |p| [ p.audience, p.facts.map(&:key) ] }
    assert_equal %w[legal_name], FormFill::FactsPack.new(data, audience: nil).facts.map(&:key), "nil is the default, not every fact"
    assert_equal %w[legal_name], FormFill::FactsPack.new(data, audience: " ").facts.map(&:key)
    assert_equal %w[loan_terms], FormFill::FactsPack.new(data, audience: "owner").facts.map(&:key)
  end
end
