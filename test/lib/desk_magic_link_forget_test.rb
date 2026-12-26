require "minitest/autorun"

# [unit] task-magic-link-forever: a desk's saved sign-in link dies with its desk.
# drop_desk_databases kills the token itself (its row lived in the desk database);
# forget_task_magic_link blanks the task's saved copy so the board stops showing it,
# and only when that copy points at THIS desk's port.
class DeskMagicLinkForgetTest < Minitest::Test
  SAVED = "http://localhost:3012/l/HkJjqSJgPpKpTEKX".freeze

  # Load the script's helpers without dispatching its CLI (the same trick as
  # test/commands/desk_database_teardown_test.rb).
  def script(task_record:)
    src = File.read(File.expand_path("../../bin/agent-worktree", __dir__)).sub(/^\s*main\b.*$/, "")
    host = Object.new
    host.instance_eval(src, File.expand_path("../../bin/agent-worktree", __dir__))
    calls = []
    host.define_singleton_method(:task_record_for_pr) { |*| task_record }
    host.define_singleton_method(:command_env) { |*| {} }
    host.define_singleton_method(:capture_status) do |*cmd, **|
      calls << cmd
      [true, "", "", 0]
    end
    [host, calls]
  end

  def record(port: "3012") = { app: { "slug" => "mcritchie-studio" }, env: { "TASK_RECORD_SLUG" => "t", "APP_PORT" => port } }

  def task_with(link) = { "metadata" => { "devops" => { "local_magic_link" => link } } }

  def test_blanks_a_saved_link_on_this_desks_port
    host, calls = script(task_record: task_with(SAVED))

    host.forget_task_magic_link(record)

    assert_equal 1, calls.size
    assert_equal ["update", "t", "--local-magic-link", "", "--local-magic-link-expires-at", ""], calls.first.drop(1)
  end

  def test_leaves_a_link_on_another_desks_port
    host, calls = script(task_record: task_with(SAVED))

    host.forget_task_magic_link(record(port: "3044"))

    assert_empty calls, "a task re-cut onto a newer desk keeps that desk's link"
  end

  def test_writes_nothing_without_a_saved_link_or_a_readable_board
    [task_with(nil), {}, nil].each do |task|
      host, calls = script(task_record: task)
      host.forget_task_magic_link(record)
      assert_empty calls
    end
  end
end
