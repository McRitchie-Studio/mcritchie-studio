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
#   raise anything else               the job failed; it is tried again
module WorkHandler
  DIR = File.join(__dir__, "work_handlers")

  class SignedOut < StandardError; end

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
    trap("TERM") do
      Thread.new do
        AgentMailbox::Children.terminate_all
        exit!(143)
      end
    end
    { "outcome" => "done", "result" => load(name).call(item) }
  rescue UsageLimit => e
    { "outcome" => "usage_limit", "reset_at" => e.reset_at&.utc&.iso8601 }.compact
  rescue SignedOut
    { "outcome" => "signed_out" }
  rescue StandardError, ScriptError => e
    { "outcome" => "handler_failed", "error" => e.class.name }
  end
end
