# The triage inbox's closing path (Triage::CloseOut, TriageFinding#close!; task
# one-context-builder).
#
# bin/rails triage:close_out — a DRY RUN: print what each open finding would get
#   (folded into a newer finding with the same title, expired past the window, or
#   kept) and write nothing.
# APPLY=1 bin/rails triage:close_out — write those closes, in one transaction.
#   EXPIRE_DAYS=<n> changes the window (default 30). Idempotent.
# bin/rails "triage:close[<slug>,<resolved|folded|expired>,<reason>]" — close ONE
#   open finding by hand, with its reason. The judgment path: `resolved` is never
#   decided by a rule.
#
# Promote stays the operator's web action (/devops/triage); these close, never mint.
namespace :triage do
  desc "Close out the open triage findings: fold duplicates, expire past the window (dry run unless APPLY=1)"
  task close_out: :environment do
    days = ENV.fetch("EXPIRE_DAYS", Triage::CloseOut::DEFAULT_EXPIRE_DAYS).to_i
    result = Triage::CloseOut.new(expire_days: days).call(apply: ENV["APPLY"] == "1")
    puts result.lines
    puts "Re-run with APPLY=1 to write these closes." unless result.applied
  end

  desc "Close one open triage finding: triage:close[slug,resolved|folded|expired,reason]"
  task :close, [ :slug, :resolution, :reason ] => :environment do |_task, args|
    finding = TriageFinding.find_by(slug: args[:slug].to_s) || abort("triage: no finding #{args[:slug].inspect}")
    begin
      finding.close!(resolution: args[:resolution], note: args[:reason])
    rescue ArgumentError, ActiveRecord::RecordInvalid => e
      abort("triage: #{finding.slug} not closed: #{e.message}")
    end
    puts "triage: #{finding.slug} closed as #{finding.resolution}: #{finding.resolution_note}"
  end
end
