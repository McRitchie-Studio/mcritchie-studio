require "fugit"

# Turns the schedules in config/work_queue.yml into work items, on the hub, so
# two Macs can never both create one (docs/agents/system/work-queue.md). Run every
# minute by WorkQueueTickJob. The item's key is its schedule and its slot, so a
# second run, or two at once, adds nothing.
#
# A slot missed because the hub was down is made when it is back, up to
# CATCH_UP_LIMIT late. `catch_up: once` makes only the newest missed slot, and a
# newer slot replaces an older one nobody has taken. `catch_up: skip` makes a slot
# only within late_by of its time, and the item expires then.
class WorkSchedules
  ZONE = "America/Denver".freeze
  CATCH_UP_LIMIT = 7.days

  class BadCron < StandardError; end

  def self.cron(schedule)
    Fugit::Cron.parse("#{schedule.cron} #{ZONE}") || raise(BadCron, "schedules.#{schedule.name}.cron does not parse")
  end

  def initialize(config: WorkQueueConfig.current)
    @config = config
  end

  # The items made. One bad schedule never stops the others.
  def tick!(now: Time.current)
    @config.schedules.each_value.filter_map do |schedule|
      make(schedule, now)
    rescue StandardError => e
      ErrorLog.capture!(e)
      nil
    end
  end

  private

  def make(schedule, now)
    # previous_time is strictly before its argument, so a slot is due on its second.
    slot = Time.zone.at(self.class.cron(schedule).previous_time(now + 1.second).to_i)
    return if slot.in_time_zone(ZONE).to_date < schedule.starts_on || slot < now - CATCH_UP_LIMIT
    return if schedule.late_by && now >= slot + schedule.late_by

    WorkItem.transaction do
      made = WorkItem.enqueue_slot!(schedule, slot, now: now)
      next unless made.created

      replace_older(schedule, made.item, now)
      made.item
    end
  end

  def replace_older(schedule, item, now)
    WorkItem.where(schedule: schedule.name, status: "queued").where("run_after < ?", item.run_after).where.not(id: item.id)
            .lock("FOR UPDATE SKIP LOCKED").each do |older|
      older.finish!("skipped", actor: "hub", detail: { "code" => "newer_slot", "item" => item.id }, now: now)
    end
  end
end
