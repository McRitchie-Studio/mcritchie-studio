require "test_helper"
require Rails.root.join("bin/lib/work_handler").to_s
require Rails.root.join("bin/lib/work_handlers/lead_note").to_s

# [unit] The lead-note handler: one note in, one proposal posted back, and every
# way it can go wrong. Claude and Commercial Welding are stand-ins.
class WorkHandlerLeadNoteTest < ActiveSupport::TestCase
  SENTINEL = "Priya cell 720-555-0177"
  ITEM = { "pointer" => "lead_note:12", "unique_key" => "commercial-welding/lead_note:12/@1767225600000", "tools" => [] }.freeze

  class Door
    attr_reader :posts, :paths

    def initialize(state: "wanted", fail_with: nil)
      @state = state
      @fail_with = fail_with
      @posts = []
      @paths = []
    end

    def at(path, _env)
      @paths << path
      self
    end

    def fetch
      raise @fail_with if @fail_with

      { "state" => @state, "record" => { "note" => SENTINEL } }
    end

    def post(body)
      @posts << body
      body["outcome"] == "answered" ? { "state" => "open", "changes" => 2, "left_out" => 1 } : { "state" => body["outcome"] }
    end
  end

  def envelope(result, **more) = JSON.generate({ "type" => "result", "is_error" => false, "result" => result }.merge(more))

  # answers: what each Claude run prints, [stdout, status, stderr].
  def handle(door, *answers, item: ITEM)
    @runs = []
    run = lambda do |argv, stdin:, timeout:, chdir:|
      @runs << { argv: argv, stdin: stdin, chdir: chdir, files: Dir.children(chdir) }
      answers.size > 1 ? answers.shift : answers.first
    end
    WorkHandlers::LeadNote.call(item, inbox: door.method(:at), run: run, claude: "/bin/claude", env: {})
  end

  def good = [ envelope(%(```json\n{"reply":"Heard.","question":null,"changes":[{"type":"add_tag"}],"extra":1}\n```)), 0, "" ]

  test "it reads the note, runs Claude once and posts the answer; the result is counts" do
    door = Door.new
    assert_equal({ "read" => true, "changes" => 2, "left_out" => 1, "failed" => false }, handle(door, good))
    assert_equal [ "/_studio/lead_notes/12/proposal?revision=1767225600000" ], door.paths
    assert_equal [ { "revision" => "1767225600000", "outcome" => "answered",
                     "answer" => { "reply" => "Heard.", "question" => nil, "changes" => [ { "type" => "add_tag" } ] } } ], door.posts
  end

  test "Claude has no tools, settings or saved session, an empty folder that is gone after, and the note only on stdin" do
    handle(Door.new, good)
    run = @runs.sole
    assert_includes run[:stdin], SENTINEL
    assert_not_includes run[:argv].join(" "), SENTINEL
    %w[--safe-mode --restricted --strict-mcp-config --no-session-persistence].each { assert_includes run[:argv], _1 }
    assert_equal "", run[:argv][run[:argv].index("--tools") + 1]
    assert_empty run[:files]
    assert_not Dir.exist?(run[:chdir])
  end

  test "an asking that is over runs no model and posts nothing" do
    door = Door.new(state: "over")
    assert_equal({ "read" => false }, handle(door, good))
    assert_empty @runs + door.posts
  end

  test "an answer that is not the JSON asked for is tried once more, then reported as failed, and the item is done" do
    door = Door.new
    assert_equal false, handle(door, [ envelope("Sure!"), 0, "" ], good)["failed"]
    door = Door.new
    assert_equal true, handle(door, [ envelope('{"changes":"none"}'), 0, "" ])["failed"]
    assert_equal [ 2, [ { "revision" => "1767225600000", "outcome" => "failed", "failure" => "bad_answer" } ] ], [ @runs.size, door.posts ]
  end

  test "a run past its time is reported as failed at once, and the item is done" do
    door = Door.new
    assert_equal true, handle(door, [ "", nil, "" ])["failed"]
    assert_equal [ 1, "timed_out" ], [ @runs.size, door.posts.sole["failure"] ]
  end

  test "out of usage or signed out: the note is given back first, then the item" do
    door = Door.new
    assert_raises(WorkHandler::UsageLimit) { handle(door, [ envelope("Claude AI usage limit reached|1767229200", is_error: true), 1, "" ]) }
    assert_equal [ "later" ], door.posts.map { _1["outcome"] }
    door = Door.new
    assert_raises(WorkHandler::SignedOut) { handle(door, [ envelope("Not logged in · Please run /login", is_error: true), 1, "" ]) }
    assert_equal [ "later" ], door.posts.map { _1["outcome"] }
  end

  test "Commercial Welding out of reach fails the item, so it is tried again" do
    assert_raises(LeadJob::Inbox::Error) { handle(Door.new(fail_with: LeadJob::Inbox::Error.new("down")), good) }
    assert_raises(ArgumentError) { handle(Door.new, good, item: ITEM.merge("pointer" => "lead_note:13")) }
  end

  test "the kind: Commercial Welding queues it, one at a time, with time for two runs, and its tool is registered" do
    kind = WorkQueueConfig.load.kinds.fetch("lead-note")
    assert_equal [ "lead_note", %w[commercial-welding], 1, [] ], [ kind.handler, kind.enqueue_by, kind.max_running, kind.tools ]
    assert_operator kind.time_limit, :>, (WorkHandlers::LeadNote::TRIES * WorkHandlers::LeadNote::CLAUDE_TIMEOUT) + 60
    assert_equal %w[read changes left_out failed], kind.result
    assert ToolRegistry.for_soul(WorkHandlers::LeadNote::SOUL, WorkHandlers::LeadNote::TOOL)
  end
end
