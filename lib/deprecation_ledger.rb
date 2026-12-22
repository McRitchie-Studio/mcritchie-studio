# frozen_string_literal: true

require "date"
require "open3"
require "yaml"

# DeprecationLedger: the one place a "two ways to do one thing" shim is dated.
#
# Each row of config/deprecations.yml names a shim (an alias, a partial, a CLI, a
# guard), its owner, its replacement, the day it was deprecated and the day it
# expires. `callers` is a regular expression for a live use of the old way.
# After `expires_on`, a row whose pattern still matches a tracked file is a
# failure: test/lib/deprecation_ledger_test.rb turns the hub's CI red until the
# callers move to the replacement and the shim is deleted.
#
# The life of a deprecation is 14 days or 2 engine releases, whichever is longer
# (Alex McRitchie's ruling, 2026-11-06). The ledger checks the 14 days; the author
# sets a later date when 2 engine releases take longer.
#
# A retired row stays with its past date, so its pattern guards against the old
# way coming back. The scan skips history: db/migrate, CHANGELOG files,
# docs/agents/archive and this ledger itself.
#
# "Today" is a Denver date, so a CI runner on UTC and a laptop in Denver agree on
# the day a row expires. studio-engine keeps the same reader (test/support/).
class DeprecationLedger
  PATH = "config/deprecations.yml"
  ZONE = "America/Denver"
  MIN_LIFE_DAYS = 14
  REQUIRED = %w[name owner replacement since expires_on callers].freeze
  SKIP = [%r{\Adb/migrate/}, %r{(?:\A|/)CHANGELOG[^/]*\z}, %r{\Adocs/agents/archive/}, %r{\Aconfig/deprecations\.yml\z}].freeze
  BINARY = /\.(?:png|jpe?g|gif|webp|ico|svg|pdf|mp[34]|mov|woff2?|ttf|otf|zip|gz|bundle|sqlite3?)\z/i

  Entry = Struct.new(:name, :owner, :replacement, :since, :expires_on, :callers, :paths, :note, keyword_init: true) do
    def pattern = Regexp.new(callers)

    def expired?(today) = expires_on < today

    def scans?(file) = paths.nil? || paths.any? { |prefix| file.start_with?(prefix) }
  end

  attr_reader :entries

  # Today's date in Denver, whatever zone the machine runs in.
  def self.today(now: Time.now) = now.in_time_zone(ZONE).to_date

  def self.load(root, path: PATH)
    rows = YAML.safe_load_file(File.join(root, path), permitted_classes: [Date]) || {}
    new(rows.fetch("deprecations", []), root: root)
  end

  def initialize(rows, root:)
    @root = root
    @entries = rows.map { |row| build(row) }
  end

  # Rows that break the ledger's own rules: a missing field, a pattern that does
  # not compile, or a life shorter than MIN_LIFE_DAYS.
  def problems
    @problems ||= []
  end

  # Expired rows with a caller still in the tree: { entry => ["path:line", ...] }.
  def expired_with_callers(today: self.class.today, files: tracked_files)
    expired = entries.select { |entry| entry.expired?(today) }
    return {} if expired.empty?

    callers_for(expired, files).reject { |_, hits| hits.empty? }
  end

  # Every row's callers today, expired or not: { entry => ["path:line", ...] }.
  def callers_for(list = entries, files = tracked_files)
    hits = list.to_h { |entry| [entry, []] }
    files.each do |file|
      scanners = list.select { |entry| entry.scans?(file) }
      next if scanners.empty?

      each_line(file) do |line, number|
        scanners.each { |entry| hits[entry] << "#{file}:#{number}" if line.match?(entry.pattern) }
      end
    end
    hits
  end

  def tracked_files
    out, status = Open3.capture2("git", "-C", @root, "ls-files", "-z")
    raise "git ls-files failed in #{@root}" unless status.success?

    out.split("\0").reject { |file| SKIP.any? { |skip| file.match?(skip) } || file.match?(BINARY) }
  end

  private

  def build(row)
    missing = REQUIRED.reject { |key| row[key].present? }
    problems << "#{row['name'] || row.inspect}: missing #{missing.join(', ')}" if missing.any?
    entry = Entry.new(**row.slice(*Entry.members.map(&:to_s)).transform_keys(&:to_sym))
    check_dates(entry) if missing.empty?
    check_pattern(entry) if row["callers"].present?
    entry
  end

  def check_dates(entry)
    unless entry.since.is_a?(Date) && entry.expires_on.is_a?(Date)
      return problems << "#{entry.name}: since and expires_on must be dates (YYYY-MM-DD)"
    end
    return if (entry.expires_on - entry.since) >= MIN_LIFE_DAYS

    problems << "#{entry.name}: lives #{(entry.expires_on - entry.since).to_i} days; the floor is #{MIN_LIFE_DAYS}"
  end

  def check_pattern(entry)
    entry.pattern
  rescue RegexpError => e
    problems << "#{entry.name}: callers does not compile (#{e.message})"
  end

  def each_line(file)
    path = File.join(@root, file)
    return unless File.file?(path)

    File.foreach(path).with_index(1) do |line, number|
      yield line.scrub, number
    end
  rescue ArgumentError, Errno::ENOENT
    nil
  end
end
