# The operator's side of the shared work queue (docs/agents/system/work-queue.md).
#
#   bin/rails work_items:list [STATUS=dead]
#   bin/rails work_items:check               (queue one runner-check, which proves the path)
#   bin/rails work_items:requeue ID=12       (a dead item gets three new attempts)
#   bin/rails work_items:drop ID=12          (a dead item is given up; its alert clears)
namespace :work_items do
  desc "List work items, newest first (STATUS narrows it)"
  task list: :environment do
    scope = WorkItem.newest_first.limit(50)
    scope = scope.where(status: ENV["STATUS"]) if ENV["STATUS"].present?
    puts "no work items" if scope.empty?
    scope.each do |item|
      puts "##{item.id} #{item.kind} #{item.app} #{item.pointer || item.schedule || '-'} #{item.status} " \
           "attempts=#{item.attempts} by=#{item.claimed_by || '-'} run_after=#{item.run_after.utc.iso8601}"
    end
  end

  desc "Queue one runner-check item, which a Mac finishes within about two minutes"
  task check: :environment do
    made = WorkItem.enqueue!(kind: "runner-check", app: "mcritchie-studio", revision: Time.current.to_i, requested_by: "operator")
    puts "queued ##{made.item.id}; read it with: bin/rails work_items:list"
  end

  desc "Give a dead item three new attempts (ID)"
  task requeue: :environment do
    WorkItem.find(ENV.fetch("ID")).requeue!(actor: "operator")
    puts "##{ENV['ID']} queued again"
  rescue KeyError, ActiveRecord::RecordNotFound, WorkItem::Refused => e
    abort "work_items:requeue: #{e.message}"
  end

  desc "Give a dead item up (ID)"
  task drop: :environment do
    WorkItem.find(ENV.fetch("ID")).drop!(actor: "operator")
    puts "##{ENV['ID']} dropped"
  rescue KeyError, ActiveRecord::RecordNotFound, WorkItem::Refused => e
    abort "work_items:drop: #{e.message}"
  end
end
