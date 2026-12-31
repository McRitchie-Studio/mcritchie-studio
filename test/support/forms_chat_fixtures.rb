require_relative "teams_fixtures"
require_relative "form_fill_fixtures"

# Builders for the forms chat tests (AgentMessages::FormFlow). Every id, name,
# address and fact is invented: this repository is public.
module FormsChatFixtures
  ADMIN_AAD = "44444444-4444-4444-8444-444444444444".freeze
  STRANGER_AAD = "55555555-5555-4555-8555-555555555555".freeze
  FOLDER = "folder-0123456789abcdef".freeze
  SUBJECT = "files@example.test".freeze
  COMPANY = "example-fabrication".freeze
  ENVS = { "FORMS_CHAT_SENDERS" => ADMIN_AAD, "FORMS_CHAT_FACTS_SUBJECT" => "company/#{COMPANY}",
           "FORMS_CHAT_DRIVE_FOLDER" => FOLDER, "FORMS_CHAT_DRIVE_SUBJECT" => SUBJECT }.freeze
  # The synthetic forms (FormFillFixtures), reached without mixing its
  # xlsx_bytes into a test that also includes TeamsFixtures' own.
  FORMS = Object.new.extend(FormFillFixtures)

  # Workspace::DriveClient's files_create, recorded.
  class FakeDrive
    Created = Struct.new(:id, :name, :web_view_link)
    attr_reader :uploads, :subjects
    attr_accessor :failure

    def initialize
      @uploads = []
      @subjects = []
    end

    def for(subject)
      @subjects << subject
      self
    end

    def files_create(name:, parents:, body: nil, content_type: nil, **)
      raise failure if failure

      @uploads << { name: name, parents: parents, body: body, content_type: content_type }
      Created.new("drive-file-#{@uploads.size}", name, "https://drive.example.test/file/d/drive-file-#{@uploads.size}/view")
    end
  end

  def self.included(base)
    base.setup do
      @forms_env_was = ENVS.keys.to_h { |key| [ key, ENV[key] ] }
      ENVS.each { |key, value| ENV[key] = value }
      AgentMessages::Answerers.reset! # the real config/agent_answerers.yml: owner only, plus the forms block
      AgentMessages::TeamsRoutes.current = teams_routes
      @drive = FakeDrive.new
      @drive_client_was = AgentMessages::FormFlow.drive_client
      AgentMessages::FormFlow.drive_client = ->(subject) { @drive.for(subject) }
      @owner = AgentPerson.seed_owner!
      company_facts!
    end
    base.teardown do
      @forms_env_was.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
      AgentMessages::FormFlow.drive_client = @drive_client_was
      AgentMessages::TeamsRoutes.reset!
      AgentMessages::Answerers.reset!
    end
  end

  def fact!(key, value, sensitivity: "ordinary", subject: COMPANY)
    Fact.create!(subject_type: "company", subject_slug: subject, key: key, value: value, sensitivity: sensitivity,
                 source_kind: "knowledge_doc", source_ref: "kd-test-1", recorded_by_session_slug: fact_session.slug)
  end

  def fact_session = @fact_session ||= AgentSession.create!(soul: "steffon", tier: "admin", issued_by: "operator_grant")

  def company_facts!
    fact!("legal-name", "Example Fabrication LLC")
    fact!("tax-id", "98-7654321", sensitivity: "sensitive")
    fact!("office-email", "office@example.test")
  end

  def flow = AgentMessages::FormFlow.new

  # A TeamsIngest whose download answers `bytes`; `calls` counts the fetches.
  # The synthetic form's bytes, built once a test (a rebuilt workbook can differ by a byte).
  def form_bytes = @form_bytes ||= FORMS.xlsx_bytes

  def forms_ingest(bytes = form_bytes, calls: [])
    files = AgentMessages::TeamsFiles.new(fetcher: lambda { |uri, io|
      calls << uri.to_s
      io.write(bytes)
    })
    AgentMessages::TeamsIngest.new(routes: teams_routes, answerers: AgentMessages::Answerers.current, files: files)
  end

  def upload_activity(name: "supplier form.xlsx", id: "1761900001000", from: ADMIN_AAD, from_name: "Pat Office", text: "", **extra)
    teams_file_activity(teams_file(name, id: "F-#{id}"), id: id, from_aad: from, from_name: from_name, text: text, **extra)
  end

  def chat_activity(text, id:, from: ADMIN_AAD, from_name: "Pat Office")
    teams_activity(text: text, id: id, channel: TeamsFixtures::PERSONAL_CHAT, conversation_type: "personal", from_aad: from, from_name: from_name)
  end

  # The plan a model run would propose, as its reply text.
  def plan_json(fills: [], questions: [], owner_only: [])
    JSON.generate("fills" => fills.map { |address, value, source| { "address" => address, "value" => value, "source" => source } },
                  "questions" => questions.map { |question, addresses| { "question" => question, "addresses" => Array(addresses) } },
                  "owner_only" => owner_only)
  end

  FIRST_PLAN = { fills: [ [ "Form!C1", "Example Fabrication LLC", "legal-name" ] ],
                 questions: [ [ "What email should the supplier use?", "Form!C4" ], [ "Does the company need a 1099?", "Form!C2" ] ] }.freeze

  # Claims `row` as the dispatcher would and completes it with the plan run's text.
  def run_turn(row, model_text, worker: "forms-test-worker")
    claimed = AgentMessage.claim!(soul: %w[alex avi], worker: worker, channel: "teams").message
    assert_equal row.id, claimed&.id, "the form row is the one a dispatcher claims"
    outcome = flow.complete!(row.reload, worker: worker, model_text: model_text)
    assert_equal :completed, outcome
    row.reload.response_text
  end

  def thread = FormThread.order(:id).last
end
