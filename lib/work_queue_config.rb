# frozen_string_literal: true

require "date"
require "yaml"

# WorkQueueConfig: config/work_queue.yml as data, validated (the fields are
# described there; docs/agents/system/work-queue.md). The hub reads it to decide
# what may be queued, and bin/dispatcher to decide what it may run.
#
# Plain Ruby, no Rails: bin/ requires it. The cron text is parsed on the hub only
# (WorkSchedules), which has the parser.
class WorkQueueConfig
  PATH = File.expand_path("../config/work_queue.yml", __dir__)
  NAME = /\A[a-z][a-z0-9-]{0,39}\z/
  # A handler, a pointer type, a result name.
  WORD = /\A[a-z][a-z0-9_]{0,39}\z/
  TOOL = /\A[A-Z][A-Za-z]{1,30}\z/
  MAX_TIME_LIMIT = 7200
  CATCH_UP = %w[once skip].freeze

  class Invalid < StandardError; end

  # max_running: claims of the kind held at once across every Mac, or nil for no limit.
  Kind = Struct.new(:name, :handler, :apps, :enqueue_by, :daily_cap, :max_running, :pointer, :tools, :time_limit,
                    :side_effects, :priority, :result, keyword_init: true)
  # late_by: seconds, or nil under catch_up: once.
  Schedule = Struct.new(:name, :kind, :app, :cron, :starts_on, :catch_up, :late_by, keyword_init: true)

  class << self
    # The file this process reads, once. Tests swap it.
    attr_writer :current

    def current = (@current ||= load)
    def load(path = PATH) = new(YAML.safe_load_file(path, aliases: false) || {})
  end

  attr_reader :kinds, :schedules

  def initialize(data)
    @kinds = map(data, "kinds").to_h { |name, row| [ name.to_s, kind_from(name.to_s, row) ] }.freeze
    @schedules = map(data, "schedules").to_h { |name, row| [ name.to_s, schedule_from(name.to_s, row) ] }.freeze
  end

  def kind(name) = kinds[name.to_s]

  private

  def map(data, key)
    value = data[key] || {}
    value.is_a?(Hash) ? value : raise(Invalid, "work queue: `#{key}` is not a map")
  end

  def check(ok, message) = ok || raise(Invalid, "work queue: #{message}")

  def list(row, key, at, shape)
    values = Array(row[key]).map(&:to_s)
    values.each { |v| check(v.match?(shape), "#{at}.#{key} #{v.inspect} is not a valid name") }
    values.freeze
  end

  def kind_from(name, row)
    at = "kinds.#{name}"
    check(name.match?(NAME), "#{name.inspect} is not a kind name")
    check(row.is_a?(Hash), "#{at} is not a map")
    check(row["handler"].to_s.match?(WORD), "#{at}.handler is not a handler name")
    check(!row["side_effects"].to_s.strip.empty?, "#{at} must say its side_effects (`none` when it has none)")
    limit = row["time_limit"]
    check(limit.is_a?(Integer) && limit.between?(1, MAX_TIME_LIMIT), "#{at}.time_limit must be 1..#{MAX_TIME_LIMIT} seconds")
    priority = row.fetch("priority", 0)
    check(priority.is_a?(Integer) && priority.between?(-100, 100), "#{at}.priority must be -100..100")
    apps = list(row, "apps", at, NAME)
    check(apps.any?, "#{at} names no apps")
    enqueue_by = list(row, "enqueue_by", at, NAME)
    check((enqueue_by - apps).empty?, "#{at}.enqueue_by names an app that is not in its apps")
    cap = row["daily_cap"]
    check(cap.nil? || (cap.is_a?(Integer) && cap.positive?), "#{at}.daily_cap must be a positive number")
    running = row["max_running"]
    check(running.nil? || (running.is_a?(Integer) && running.positive?), "#{at}.max_running must be a positive number")
    check(enqueue_by.empty? || cap, "#{at} is queued by an app, so it needs a daily_cap")
    Kind.new(name: name, handler: row["handler"].to_s, apps: apps, enqueue_by: enqueue_by, daily_cap: cap,
             max_running: running, pointer: list(row, "pointer", at, WORD), tools: list(row, "tools", at, TOOL), time_limit: limit,
             side_effects: row["side_effects"].to_s.strip, priority: priority,
             result: list(row, "result", at, WORD)).freeze
  end

  def schedule_from(name, row)
    at = "schedules.#{name}"
    check(name.match?(NAME), "#{name.inspect} is not a schedule name")
    check(row.is_a?(Hash), "#{at} is not a map")
    kind = kinds[row["kind"].to_s]
    check(kind, "#{at}.kind #{row['kind'].inspect} is not a kind in this file")
    check(kind.apps.include?(row["app"].to_s), "#{at}.app #{row['app'].inspect} is not one of #{kind.name}'s apps")
    check(row["cron"].to_s.split.size == 5, "#{at}.cron must have five fields")
    check(CATCH_UP.include?(row["catch_up"]), "#{at}.catch_up must be #{CATCH_UP.join(' or ')}")
    skip = row["catch_up"] == "skip"
    late = row["late_by"]
    check(skip ? late.is_a?(Integer) && late.positive? : late.nil?,
          "#{at}.late_by (minutes) goes with catch_up: skip, and only with it")
    Schedule.new(name: name, kind: kind.name, app: row["app"].to_s, cron: row["cron"].to_s,
                 starts_on: date(row["starts_on"], at), catch_up: row["catch_up"],
                 late_by: skip ? late * 60 : nil).freeze
  end

  # YAML reads a bare 2027-01-05 as a Date only when Date is permitted, so the
  # file quotes it.
  def date(value, at)
    Date.iso8601(value.to_s)
  rescue Date::Error
    raise Invalid, "work queue: #{at}.starts_on must be \"YYYY-MM-DD\", quoted"
  end
end
