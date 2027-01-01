# Every minute in production (config/recurring.yml): make the schedule slots that
# are due, and close the work items that expired or ran out of attempts. Its own
# job, not a step of AgentDispatcherAlertJob, so a fault here never quiets the
# floor alert. docs/agents/system/work-queue.md.
class WorkQueueTickJob < ApplicationJob
  queue_as :default

  def perform
    WorkSchedules.new.tick!
    WorkItem.sweep!
  end
end
