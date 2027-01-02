require "test_helper"

# [unit] FormThread's status list and its CHECK constraint are one list.
class FormThreadTest < ActiveSupport::TestCase
  test "[unit] the status CHECK holds FormThread::STATUSES, and the model validates the same list" do
    definition = ActiveRecord::Base.connection.select_value(
      "SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conname = 'form_threads_status_known'"
    )

    assert_equal FormThread::STATUSES.sort, definition.scan(/'([a-z_]+)'/).flatten.sort
    assert_equal %w[asking planning], FormThread::OPEN.sort
    thread = FormThread.new(status: "limbo")
    assert_not thread.valid?
    assert thread.errors[:status].any?
  end
end
