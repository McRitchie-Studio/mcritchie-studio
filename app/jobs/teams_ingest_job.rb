# Stores one Teams activity as an AgentMessage, or records a conversation
# reference from an install event (AgentMessages::TeamsIngest), off the
# webhook's request so the Bot Framework gets its answer at once
# (Webhooks::TeamsMessagesController). Idempotent: a retried delivery finds the
# row the first one stored.
class TeamsIngestJob < ApplicationJob
  queue_as :default

  # An uploaded file's downloadUrl is pre-authorised (AgentMessages::TeamsFiles):
  # the activity never goes to the log, and the webhook seals the URL before it
  # enqueues (TeamsFiles.seal), so the stored arguments hold no bearer link.
  self.log_arguments = false

  def perform(activity)
    AgentMessages::TeamsIngest.new.call(activity)
  end
end
