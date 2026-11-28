# The hourly front-door check (config/recurring.yml, production): every active
# studio-engine app's sign-in page and mail transport (ErrorAlerts::FrontDoorProbe).
# A red check is an ErrorAlert, posted to Discord at most once an hour while it
# stays red. Runs on the hub's Solid Queue scheduler, because the client apps
# run no worker of their own. Guide: docs/agents/system/error-alerts.md.
#
# Best effort, like DailyAppReportJob: a crash is an ErrorLog receipt, never a
# retry storm; the next hour runs again.
class FrontDoorProbeJob < ApplicationJob
  queue_as :default
  discard_on StandardError

  def perform
    # QA boots RAILS_ENV=production; only production's board probes.
    return if Studio.qa_environment?

    ErrorAlerts::FrontDoorProbe.new.run
  rescue StandardError => e
    ErrorLog.capture!(e)
  end
end
