require "test_helper"
require "tmpdir"
require_relative "../support/form_fill_fixtures"

# [integration] bin/form-fill's four verbs in order, on the synthetic .xls:
# extract, plan (the model is a canned reply), fill, file. Drive is the real
# Workspace::DriveClient over a recording service, so the request it builds is
# the one asserted: a shared-drive upload into the named folder.
class FormFillRoundTripTest < ActiveSupport::TestCase
  include FormFillFixtures

  class DriveService
    attr_reader :calls

    def initialize = @calls = []

    def create_file(metadata, upload_source: nil, content_type: nil, fields: nil, supports_all_drives: nil)
      @calls << { name: metadata.name, parents: metadata.parents, bytes: upload_source.read, content_type: content_type,
                  fields: fields, supports_all_drives: supports_all_drives }
      Google::Apis::DriveV3::File.new(id: "file-1", name: metadata.name, web_view_link: "https://drive.example.test/file-1")
    end
  end

  REPLY = {
    "fills" => [ { "address" => "Form!C3", "value" => "Example Fabrication LLC", "source" => "legal_name" },
                 { "address" => "Form!E8", "value" => "No", "source" => "needs_1099" },
                 { "address" => "Form!A23", "value" => "Example Fabrication LLC", "source" => "legal_name" } ],
    "questions" => [ { "question" => "Which email takes remittance advice?", "addresses" => [ "Form!H17" ] } ],
    "owner_only" => []
  }.freeze

  setup do
    require "google/apis/drive_v3"
    @dir = Dir.mktmpdir("form-fill-round-trip")
    @form = File.join(@dir, "supplier_form.xls")
    File.binwrite(@form, xls_bytes)
    File.write(path("facts.yml"), <<~YAML)
      applicant: Example Fabrication LLC
      audience: [office_admin]
      facts:
        - { key: legal_name, value: Example Fabrication LLC, as_of: 2026-01-01, source: Articles of organization }
        - { key: needs_1099, value: "No", source: The owner, audience: [office_admin] }
        - { key: loan_terms, value: private, audience: [owner] }
    YAML
  end

  teardown { FileUtils.remove_entry(@dir) }

  def path(name) = File.join(@dir, name)

  def run_cli(*argv, **options)
    out = StringIO.new
    err = StringIO.new
    [ FormFill::Cli.run(argv, out: out, err: err, **options), out.string, err.string ]
  end

  test "[integration] extract, a stubbed plan, fill and a stubbed Drive upload make one round trip" do
    prompt = nil
    service = DriveService.new
    original = File.binread(@form)

    assert_equal 0, run_cli("extract", @form, "--out", path("fields.json")).first
    status, = run_cli("plan", path("fields.json"), "--facts", path("facts.yml"), "--audience", "office_admin", "--out", path("plan.json"),
                      plan_runner: ->(text) { prompt = text; JSON.generate(REPLY) })
    assert_equal 0, status
    plan = JSON.parse(File.read(path("plan.json")))
    assert_equal %w[Form!C3 Form!E8], plan["fills"].map { |f| f["address"] }
    assert_equal [ "Form!A23" ], plan["refused"].map { |r| r["address"] }, "the signature fill was thrown out"
    assert_equal 1, plan["questions"].first["n"]
    assert_includes prompt, "legal_name"
    refute_includes prompt, "loan_terms", "a fact outside the audience never reaches the model"

    status, out, = run_cli("fill", @form, path("plan.json"), "--out", path("supplier_form - FILLED.xls"))
    assert_equal [ 0, 2 ], [ status, JSON.parse(out)["written"] ]
    assert_equal original, File.binread(@form)
    filled = FormFill::Xls.new(File.binread(path("supplier_form - FILLED.xls"))).sheets[0]
    assert_equal [ "Example Fabrication LLC", "X", nil ], [ filled.text(2, 2), filled.text(7, 6), filled.text(22, 0) ]

    client = Workspace::DriveClient.new(subject: "team@example.test", service: service)
    status, out, = run_cli("file", path("supplier_form - FILLED.xls"), "--drive-folder", "0AExampleFolder123", "--subject", "team@example.test",
                           drive_client: client)
    assert_equal [ 0, "https://drive.example.test/file-1" ], [ status, JSON.parse(out)["link"] ]
    sent = service.calls.sole
    assert_equal [ "supplier_form - FILLED.xls", [ "0AExampleFolder123" ], "application/vnd.ms-excel", true ],
                 sent.values_at(:name, :parents, :content_type, :supports_all_drives)
    assert_equal File.binread(path("supplier_form - FILLED.xls")), sent[:bytes]
    assert_includes sent[:fields], "webViewLink"
  end

  test "[integration] each verb refuses bad input with exit 1 or 2 and says why" do
    assert_equal 2, run_cli("extract").first
    assert_raises(OptionParser::InvalidOption) { run_cli("fill", @form, path("plan.json"), "--out", path("x.xls"), "--force") }
    assert_equal 2, run_cli("fill", @form, path("plan.json"), "stray", "--out", path("x.xls")).first
    status, out, = run_cli("file", @form, "--drive-folder", "0AExampleFolder123", "--subject", "team@example.test", "--help", drive_client: Object.new)
    assert_equal [ 0, true ], [ status, out.start_with?("usage: bin/form-fill extract") ], "--help after a verb runs nothing"
    assert_equal 2, run_cli("shred", @form).first
    assert_equal 2, run_cli("file", @form, "--subject", "team@example.test").first
    status, _, err = run_cli("extract", path("facts.yml"))
    assert_equal 1, status
    assert_match(/not a form the engine reads/, err)
    status, _, err = run_cli("file", @form, "--drive-folder", "bad id", "--subject", "team@example.test", drive_client: Object.new)
    assert_equal 1, status
    assert_match(/Drive folder id/, err)
    failing = Object.new.tap { |c| c.define_singleton_method(:files_create) { |**| raise IOError, "socket closed" } }
    status, _, err = run_cli("file", @form, "--drive-folder", "0AExampleFolder123", "--subject", "team@example.test", drive_client: failing)
    assert_equal 1, status
    assert_match(/may have landed: look in the folder/, err)
  end

  test "[integration] the bin script itself runs extract and refuses an unknown flag" do
    out, err, status = Open3.capture3(Rails.root.join("bin/form-fill").to_s, "extract", @form)

    assert status.success?, err
    assert_equal 15, JSON.parse(out)["fields"].size, err

    _, err, status = Open3.capture3(Rails.root.join("bin/form-fill").to_s, "fill", @form, "plan.json", "--out", path("x.xls"), "--force")
    assert_equal [ 2, false ], [ status.exitstatus, File.exist?(path("x.xls")) ], "an unknown flag refuses before anything is written"
    assert_match(/invalid option: --force/, err)
  end
end
