# frozen_string_literal: true

require "json"

# The STATE BRIEF a terminal session starts with: a few lines that say what is in
# flight right now, read from the board in ONE short request
# (GET /api/v1/state_brief, Api::V1::StateBriefsController, built by the board's
# StateBrief service). The entry docs and the dreams give a session its rules; this
# gives it the state it otherwise has to go and look for: the tasks in `building`
# and `submitted` with their souls, the current release, and anything red.
#
# Silent by construction. No token, a board that does not answer inside the
# timeout, a board that predates the endpoint (404), or a body that is not the
# expected shape all yield "", and the session starts as it did before.
#
# Every field prints as one bounded line, whatever the board sent: a task title is
# text a person or an agent wrote, and it lands in a fresh agent's context.
module StateBrief
  PATH = "/api/v1/state_brief"
  OPEN_TIMEOUT = 1
  READ_TIMEOUT = 2
  HEADER = "## In flight right now (the board, read at session start)"
  TASK_LIMIT = 8
  RED_LIMIT = 4
  FIELD_LIMIT = 80
  LINE_LIMIT = 200
  UNPRINTABLE = /[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/
  STAGES = %w[building submitted].freeze

  module_function

  # The block for a session start, or "". `api` is an AgentApi built with this
  # module's timeouts; `get` is injectable so a test needs no socket.
  def session_block(api:, get: nil)
    render(fetch(api, get))
  rescue StandardError
    ""
  end

  # The board's answer as a Hash, or nil on any failure.
  def fetch(api, get = nil)
    get ||= ->(bearer) { api.http_get(PATH, bearer: bearer) }
    res = read(api, get)
    return nil unless res && res.code.to_i.between?(200, 299)

    body = JSON.parse(res.body)
    body.is_a?(Hash) && body["data"].is_a?(Hash) ? body["data"] : nil
  rescue StandardError
    nil
  end

  # The same credential order as the insight feed: a held login, then the
  # machine's harness key, then the shared token. A request the board did not
  # answer (nil) ends the read at once: a slow board costs one timeout, never three.
  def read(api, get)
    session = api.held_session
    if session
      res = get.call(session["token"])
      return res unless res && res.code.to_i == 401
    end
    key = api.respond_to?(:harness_key) ? api.harness_key : nil
    if key
      res = get.call(key)
      return res unless res && [ 401, 403 ].include?(res.code.to_i)
    end
    token = api.token
    token && get.call(token)
  end

  # ── Pure formatter (unit-tested directly) ─────────────────────────────────

  def render(data)
    return "" unless data.is_a?(Hash)

    lines = task_lines(data["tasks"], data["counts"]) + [ release_line(data["release"]) ] + red_lines(data["red"])
    lines = lines.compact.reject(&:empty?)
    return "" if lines.empty?

    ([ HEADER ] + lines).join("\n")
  end

  # One line per stage: "- building (3): slug (soul), slug (soul, BLOCKED rework) …".
  def task_lines(tasks, counts)
    rows = Array(tasks).select { |t| t.is_a?(Hash) }
    counts = counts.is_a?(Hash) ? counts : {}
    STAGES.map do |stage|
      mine = rows.select { |t| t["stage"].to_s == stage }
      total = [ counts[stage].to_i, mine.size ].max
      next if total.zero?

      shown = mine.first(TASK_LIMIT).map { |t| task_label(t) }.reject(&:empty?)
      more = total - shown.size
      shown << "#{more} more" if more.positive?
      cap("- #{stage} (#{total}): #{shown.join(', ')}", LINE_LIMIT * 3)
    end
  end

  def task_label(task)
    slug = field(task["slug"])
    return "" if slug.empty?

    notes = [ field(task["soul"]) ]
    notes << "BLOCKED #{field(task['block_kind'])}".strip if task["blocked"]
    notes << "waiting on Alex McRitchie" if task["approval"].to_s == "waiting"
    notes = notes.reject(&:empty?)
    notes.empty? ? slug : "#{slug} (#{notes.join(', ')})"
  end

  def release_line(release)
    return "- release: none open" unless release.is_a?(Hash)

    slug = field(release["slug"])
    return "- release: none open" if slug.empty?

    parts = [ field(release["state"]), field(release["stage"]) ].reject(&:empty?).uniq
    tasks = release["tasks"].to_i
    line = "- release: #{slug}"
    line += " — #{parts.join(', stage ')}" unless parts.empty?
    line += ", #{tasks} task#{'s' unless tasks == 1}" if tasks.positive?
    cap(line, LINE_LIMIT)
  end

  def red_lines(red)
    rows = Array(red).map { |r| field(r, LINE_LIMIT - 10) }.reject(&:empty?)
    lines = rows.first(RED_LIMIT).map { |r| "- RED: #{r}" }
    lines << "- RED: #{rows.size - RED_LIMIT} more" if rows.size > RED_LIMIT
    lines
  end

  def field(value, limit = FIELD_LIMIT)
    cap(value.to_s.gsub(UNPRINTABLE, " ").squeeze(" ").strip, limit)
  end

  def cap(text, limit)
    text.length > limit ? "#{text[0, limit - 1]}…" : text
  end
end
