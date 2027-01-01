# frozen_string_literal: true

require "time"
require_relative "agent_mailbox"

# The handler side of the shared work queue (docs/agents/system/work-queue.md): it
# loads one handler and turns what it does into the answer bin/dispatcher reads.
#
#   WorkHandlers::<Name>.call(item)   returns the result Hash: numbers and
#                                     booleans, under the names its kind declares
#   raise WorkHandler::UsageLimit     Claude is out of usage (reset_at: optional)
#   raise WorkHandler::SignedOut      the claude CLI is signed out
#   raise WorkHandler::NotReady       this Mac or this kind is not set up (no
#                                     credential, bad config): the kind rests
#   raise anything else               this item failed; it alone waits, and is
#                                     tried again
#
# THE FAULT. A handler that ran and raised failed on its item ("item"). One that
# will not load, misses code it needs, or raises NotReady fails on every item
# ("kind"). WorkLane#pause_after rests the one or the other.
module WorkHandler
  DIR = File.join(__dir__, "work_handlers")

  # A stopped job's children get this long after TERM before KILL.
  CHILD_GRACE = 2

  class SignedOut < StandardError; end
  class NotReady < StandardError; end

  class UsageLimit < StandardError
    attr_reader :reset_at

    def initialize(reset_at: nil)
      super("Claude usage limit")
      @reset_at = reset_at
    end
  end

  module_function

  def names = Dir.children(DIR).filter_map { |file| file[/\A([a-z][a-z0-9_]*)\.rb\z/, 1] }.sort
  def known?(name) = names.include?(name)

  def load(name)
    require File.join(DIR, name)
    WorkHandlers.const_get(name.split("_").map(&:capitalize).join)
  end

  # The answer as a Hash. A handler's children (a headless Claude) run in process
  # groups of their own, so a stop is passed on to them.
  def run(name, item)
    trap("TERM") { Thread.new { end_job } }
    handler = begin
      load(name)
    rescue StandardError, ScriptError => e
      return failed(e, "kind")
    end
    { "outcome" => "done", "result" => handler.call(item) }
  rescue UsageLimit => e
    { "outcome" => "usage_limit", "reset_at" => e.reset_at&.utc&.iso8601 }.compact
  rescue SignedOut
    { "outcome" => "signed_out" }
  rescue NotReady, ScriptError => e
    failed(e, "kind")
  rescue StandardError => e
    failed(e, "item")
  end

  def failed(error, fault) = { "outcome" => "handler_failed", "error" => error.class.name, "fault" => fault }

  # End this job when the dispatcher that started it is gone. launchd kills a
  # dispatcher that is slow to stop, and a killed one can pass nothing on. `pid` is
  # what the dispatcher says of itself: one that died while this process started is
  # already not the parent. nil, from a run by hand: whoever the parent is now.
  def follow_dispatcher(pid = nil)
    pid ||= Process.ppid
    Thread.new do
      sleep 1 while Process.ppid == pid
      end_job
    end
  end

  def end_job
    AgentMailbox::Children.terminate_all
    (CHILD_GRACE * 20).times { AgentMailbox::Children.pids.empty? ? break : sleep(0.05) }
    AgentMailbox::Children.terminate_all("KILL")
    exit!(143)
  end
end
