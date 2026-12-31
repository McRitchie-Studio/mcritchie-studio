# frozen_string_literal: true

# LeadSweep: the weekly Commercial Welding warm-lead sweep (bin/lead-sweep).
#
# One run:
#   1. GET  <base>/_studio/outreach_sweep under a tooling session: the leads CW
#      Outreach already holds and their recent headlines (skipped by --dry-run).
#   2. A headless `claude -p` on Alex McRitchie's claude.ai subscription, with
#      the SOP docs/agents/agents/alex/sops/lead-sweep.md as the method, writes
#      sweep.json in the run folder: new leads and news dated since the last
#      successful run.
#   3. Payload.validate checks that JSON. Any structural error fails the run, and
#      nothing is posted.
#   4. POST the payload (skipped by --dry-run), then write summary.md and
#      advance the state file.
#
# The parts it shares with bin/research and bin/validate are in bin/lib/lead_job.rb;
# bin/lib/lead_research.rb reuses Payload and Runner from here.
#
# Everything a run produced stays in <projects>/.agents/epics/lead-sweeps/<date>/.
# Runbook: the SOP above, section "The weekly runner".

require_relative "lead_job"

module LeadSweep
  LABEL = "studio.mcritchie.lead-sweep"
  BASE_URL = LeadJob::BASE_URL
  ENDPOINT = "/_studio/outreach_sweep"
  SOUL = LeadJob::SOUL
  TOOL = LeadJob::TOOL
  SOP_REL = "docs/agents/agents/alex/sops/lead-sweep.md"
  MAX_LEADS = 150
  MAX_NEWS = 300

  module_function

  def projects_dir(env = ENV) = LeadJob.projects_dir(env)

  STORE = "lead-sweeps"

  def out_root(env = ENV) = LeadJob.out_root(store: STORE, root_env: "LEAD_SWEEP_ROOT", env: env)

  def log_path(env = ENV, home: Dir.home)
    path = env["LEAD_SWEEP_LOG"].to_s.strip
    path.empty? ? File.join(home, "Library/Logs/lead-sweep.log") : path
  end

  def sop_path = LeadJob.sop_path(SOP_REL)

  def batch_id(date) = "lead-sweep-#{date.iso8601}"

  State = LeadJob::State
  Researcher = LeadJob::Claude

  # ---------------------------------------------------------------- validation
  # The CW inbox contract (commercial-welding, task outreach-sweep-inbox-endpoint).
  module Payload
    module_function

    LEAD_TEXT = %w[segment location phone hook angle opener].freeze
    # The CW models' limits (OutreachContact, OutreachNewsItem); the server answers
    # 422 past them and saves nothing, so the runner refuses first.
    CONTACT_FIELDS = { "name" => 120, "title" => 240, "phone" => 80, "email" => 200, "link" => 500, "note" => 240 }.freeze
    EMAIL = URI::MailTo::EMAIL_REGEXP
    NEWS_FIELDS = %w[published_on headline url source summary].freeze
    DATE = /\A\d{4}-\d{2}-\d{2}\z/.freeze

    Result = Struct.new(:payload, :errors, :dropped, keyword_init: true) do
      def ok? = errors.empty?
    end

    # raw: the Hash Claude wrote. Returns a Result whose payload is the POST body
    # (with batch_id and ran_at) when errors is empty. dropped lists items cut on
    # purpose (dated before `since`, or a repeat), each with its reason.
    #
    # existing: the companies CW Outreach already holds (the GET). A "new" lead
    # for one of them is not sent as a lead: its dated news goes in `news`.
    #
    # news_required: whether every new lead must carry a dated news item (the
    # weekly sweep's rule; CW itself imports a lead without one). A block sees
    # each new lead with the row it came from, may complete the lead, and returns
    # the reason to drop it, or nil to keep it.
    def validate(raw, batch_id:, ran_at:, today:, since:, existing: [], max_leads: MAX_LEADS, news_required: true)
      errors = []
      dropped = []
      unless raw.is_a?(Hash)
        return Result.new(payload: nil, errors: [ "the output is not a JSON object" ], dropped: [])
      end

      leads_in = raw.fetch("leads", [])
      news_in = raw.fetch("news", [])
      errors << "leads is not an array" unless leads_in.is_a?(Array)
      errors << "news is not an array" unless news_in.is_a?(Array)
      return Result.new(payload: nil, errors: errors, dropped: []) unless errors.empty?

      errors << "#{leads_in.size} leads is over the limit of #{max_leads}" if leads_in.size > max_leads
      errors << "#{news_in.size} news items is over the limit of #{MAX_NEWS}" if news_in.size > MAX_NEWS

      held = existing.to_h { |name| [ name.to_s.strip.downcase, name.to_s.strip ] }
      moved = []
      seen = {}
      leads = leads_in.each_with_index.filter_map do |row, i|
        lead = lead_row(row, "leads[#{i}]", errors, today, news_required)
        next unless lead

        key = lead["company"].downcase
        if held[key]
          moved << { "company" => held[key] }.merge(lead["news"]) if lead["news"]
          dropped << "#{lead['company']}: already in CW Outreach; " \
                     "#{lead['news'] ? 'its news is sent as news instead' : 'it brought no news'}"
          next
        end
        if seen[key]
          dropped << "#{lead['company']}: a repeat of an earlier lead in this run"
          next
        end
        if block_given? && (reason = yield(lead, row))
          dropped << "#{lead['company']}: #{reason}"
          next
        end
        seen[key] = true
        lead
      end

      news = news_in.each_with_index.filter_map do |row, i|
        item = news_row(row, "news[#{i}]", errors, today)
        next unless item

        if Date.iso8601(item["published_on"]) < since
          dropped << "#{item['company']}: news dated #{item['published_on']}, before #{since.iso8601}"
          next
        end
        item
      end

      news += moved.reject { |m| Date.iso8601(m["published_on"]) < since }
      errors << "#{news.size} news items is over the limit of #{MAX_NEWS}" if news.size > MAX_NEWS && news_in.size <= MAX_NEWS
      payload = { "batch_id" => batch_id, "ran_at" => ran_at.iso8601, "leads" => leads, "news" => news }
      Result.new(payload: errors.empty? ? payload : nil, errors: errors, dropped: dropped)
    end

    def lead_row(row, at, errors, today, news_required)
      return add(errors, "#{at} is not an object") unless row.is_a?(Hash)

      company = text(row["company"])
      return add(errors, "#{at}.company is required") if company.nil?
      return add(errors, "#{at}.company is over 160 characters") if company.length > 160

      lead = { "company" => company }
      LEAD_TEXT.each do |field|
        value = row[field]
        next if value.nil?
        return add(errors, "#{at}.#{field} is not a string") unless value.is_a?(String)

        lead[field] = value.strip unless value.strip.empty?
      end
      sources = source_lines(row["sources"], "#{at}.sources", errors)
      lead["sources"] = sources if sources
      contacts = Array(row["contacts"]).each_with_index.filter_map { |c, j| contact(c, "#{at}.contacts[#{j}]", errors) }
      lead["contacts"] = contacts unless contacts.empty?
      return lead if !news_required && [ nil, {} ].include?(row["news"])

      # The dated-event rule: every new lead carries its dated news item.
      return add(errors, "#{at}.news is required (the dated event)") unless row["news"].is_a?(Hash)

      news = news_fields(row["news"], "#{at}.news", errors, today)
      return nil unless news

      lead["news"] = news
      lead
    end

    def news_row(row, at, errors, today)
      return add(errors, "#{at} is not an object") unless row.is_a?(Hash)

      company = text(row["company"])
      return add(errors, "#{at}.company is required") if company.nil?

      fields = news_fields(row, at, errors, today)
      fields && { "company" => company[0, 160] }.merge(fields)
    end

    def news_fields(row, at, errors, today)
      published = text(row["published_on"])
      return add(errors, "#{at}.published_on must be YYYY-MM-DD") unless published&.match?(DATE)

      date = begin
        Date.iso8601(published)
      rescue ArgumentError
        return add(errors, "#{at}.published_on #{published} is not a date")
      end
      return add(errors, "#{at}.published_on #{published} is in the future") if date > today

      headline = text(row["headline"])
      return add(errors, "#{at}.headline is required") if headline.nil?
      return add(errors, "#{at}.headline is over 300 characters") if headline.length > 300

      out = { "published_on" => published, "headline" => headline }
      url = text(row["url"])
      if url
        return add(errors, "#{at}.url is not an http(s) URL: #{url}") unless http_url?(url)

        out["url"] = url
      end
      source = text(row["source"])
      return add(errors, "#{at}.source is over 300 characters") if source && source.length > 300

      out["source"] = source if source
      summary = text(row["summary"])
      out["summary"] = summary if summary
      out
    end

    def contact(row, at, errors)
      return add(errors, "#{at} is not an object") unless row.is_a?(Hash)

      name = text(row["name"])
      return add(errors, "#{at}.name is required") if name.nil?

      out = {}
      CONTACT_FIELDS.each do |field, max|
        value = text(row[field])
        next if value.nil?
        return add(errors, "#{at}.#{field} is over #{max} characters") if value.length > max

        out[field] = value
      end
      return add(errors, "#{at}.link is not an http(s) URL") if out["link"] && !http_url?(out["link"])
      return add(errors, "#{at}.email is not an email address") if out["email"] && !out["email"].match?(EMAIL)

      out
    end

    # sources: one URL per line (a String) or an Array of URLs; the row format is
    # the String.
    def source_lines(value, at, errors)
      return nil if value.nil?

      lines = value.is_a?(Array) ? value.map(&:to_s) : value.to_s.split("\n")
      lines = lines.map(&:strip).reject(&:empty?).uniq
      bad = lines.reject { |l| http_url?(l) }
      return add(errors, "#{at} has a line that is not an http(s) URL: #{bad.first}") unless bad.empty?

      lines.empty? ? nil : lines.join("\n")
    end

    def http_url?(value) = LeadJob::Json.http_url?(value)

    def text(value)
      return nil if value.nil?

      s = value.to_s.strip
      s.empty? ? nil : s
    end

    def add(errors, message)
      errors << message
      nil
    end

    def extract(**texts) = LeadJob::Json.extract(**texts)
  end

  # ---------------------------------------------------------------- the inbox
  HINTS = { "404" => "the CW app does not serve the sweep inbox", "413" => "the batch is too big",
            "422" => "a row was refused; nothing was saved" }.freeze

  # The prompt: the SOP, then this run's facts and the output contract.
  def prompt(sop_text:, today:, since:, existing:)
    <<~PROMPT
      #{sop_text.strip}

      ---

      # This run

      - Today: #{today.iso8601} (#{today.strftime('%A')}).
      - Report only events dated on or after #{since.iso8601}, or a deadline still to come.
      - Your working folder is the current directory. Write your answer there as `sweep.json`.
        Do not read or write anything outside it.
      - Limits: at most #{MAX_LEADS} leads and #{MAX_NEWS} news items. Fewer, verified leads beat many thin ones.

      ## Leads CW Outreach already holds

      Do not add these as new leads. News about one of them goes in `news`, with `company`
      spelled as below.

      ```json
      #{JSON.pretty_generate(existing)}
      ```

      ## The output: sweep.json

      ```json
      {
        "leads": [
          { "company": "≤160 chars, required", "segment": "Water / public works", "location": "City, CO",
            "phone": "303-555-0100 (main line; source page)",
            "hook": "The dated event in one or two sentences.\\nProject owner: X.",
            "angle": "Why CW fits, in one sentence.", "opener": "The quoted first line of the call.",
            "sources": "https://first-source\\nhttps://second-source",
            "contacts": [ { "name": "≤120, required", "title": "≤240", "phone": "", "email": "", "link": "https://", "note": "(confirm) when the page is older than 12 months" } ],
            "news": { "published_on": "YYYY-MM-DD, required, not in the future", "headline": "≤300, required",
                      "url": "https://", "source": "site.com", "summary": "What happened, from the page." } }
        ],
        "news": [
          { "company": "an existing lead, spelled as above", "published_on": "YYYY-MM-DD", "headline": "≤300",
            "url": "https://", "source": "site.com", "summary": "" }
        ]
      }
      ```

      Leave out a field you do not have; never invent one. When you have written sweep.json,
      answer with one line: the counts of leads and news you wrote.
    PROMPT
  end

  # ---------------------------------------------------------------- the run
  # bin/research runs the same steps (LeadResearch::Runner); what differs between
  # the two is the hooks below.
  class Runner < LeadJob::Runner
    def initialize(root: LeadSweep.out_root, sop_path: LeadSweep.sop_path, **options)
      super
    end

    def name = "lead-sweep"
    def batch_id(ran_at) = LeadSweep.batch_id(ran_at.to_date)
    def folder(ran_at) = ran_at.to_date.iso8601
    def prompt(**facts) = LeadSweep.prompt(**facts)
    def check(raw, **facts) = Payload.validate(raw, **facts)

    def state = State.new(File.join(@root, "state.json"))

    def run(dry_run: false, since: nil)
      ran_at = @clock.call
      today = ran_at.to_date
      run_dir = File.join(@root, folder(ran_at))
      outcome = begin
        @keep_awake.call(:start)
        sweep(ran_at, today, run_dir, dry_run: dry_run, since_override: since)
      rescue Failure => e
        state.record_failure!(ran_at: ran_at, reason: e.message, run_dir: run_dir) unless dry_run
        Outcome.new(ok: false, line: "#{name}: FAILED #{today.iso8601}: #{e.message}", run_dir: run_dir)
      ensure
        @keep_awake.call(:stop)
      end
      log(outcome.line)
      @notifier.call(outcome.line)
      outcome
    end

    private

    def sweep(ran_at, today, run_dir, dry_run:, since_override:)
      since = state.since(today: today, override: since_override)
      batch = batch_id(ran_at)
      FileUtils.mkdir_p(run_dir)
      log("#{name}: #{batch}#{' (dry run)' if dry_run}; events since #{since.iso8601}; folder #{run_dir}")

      preflight!

      existing = { "leads" => [] }
      inbox = nil
      unless dry_run
        inbox = LeadJob::Inbox.new(base_url: @base_url, session: @session, endpoint: ENDPOINT, hints: HINTS)
        existing = guarded { inbox.fetch }
        log("#{name}: CW Outreach holds #{Array(existing['leads']).size} lead(s)")
      end
      write(run_dir, "existing-leads.json", JSON.pretty_generate(existing))

      text = prompt(sop_text: File.read(@sop_path, encoding: "UTF-8"), today: today, since: since, existing: existing)
      write(run_dir, "prompt.md", text)
      FileUtils.rm_f(File.join(run_dir, "sweep.json"))
      log("#{name}: claude is researching (up to #{@claude_timeout / 60} minutes)")
      result = Researcher.run(claude: @claude, prompt: text, dir: run_dir, timeout: @claude_timeout,
                              source_env: @source_env)
      raise Failure, result.reason unless result.ok

      raw = LeadJob::Json.read(run_dir, "sweep.json", result.result_text)
      raise Failure, "claude wrote no JSON sweep (no sweep.json, no JSON in its answer)" if raw.nil?

      write(run_dir, "raw-output.json", JSON.pretty_generate(raw))
      held = Array(existing["leads"]).filter_map { |l| l["company"] if l.is_a?(Hash) }
      checked = check(raw, batch_id: batch, ran_at: ran_at, today: today, since: since, existing: held)
      unless checked.ok?
        write(run_dir, "errors.txt", "#{checked.errors.join("\n")}\n")
        raise Failure, "the sweep JSON is invalid, nothing was posted (#{checked.errors.size} error(s), " \
                       "first: #{checked.errors.first}; all in errors.txt)"
      end
      payload = checked.payload
      write(run_dir, "payload.json", JSON.pretty_generate(payload))

      response = nil
      unless dry_run
        response = guarded { inbox.post(payload) }
        write(run_dir, "response.json", JSON.pretty_generate(response))
        state.record_success!(ran_at: ran_at, batch_id: batch, since: since, run_dir: run_dir)
      end
      write(run_dir, "summary.md", summary(batch, since, payload, checked.dropped, response, dry_run))
      Outcome.new(ok: true, line: line(batch, payload, response, dry_run), run_dir: run_dir)
    end

    def line(batch, payload, response, dry_run)
      found = "#{payload['leads'].size} lead(s), #{payload['news'].size} news"
      return "#{name}: ok #{batch} (dry run): #{found} validated, nothing posted" if dry_run

      dup = response["duplicate"] ? " (a repeat batch: nothing new saved)" : ""
      "#{name}: ok #{batch}: #{found} sent; #{response['leads_created'].to_i} new on the bench, " \
        "#{response['news_created'].to_i} news saved#{dup}"
    end

    def lead_line(lead)
      return "- **#{lead['company']}** (#{lead['segment']}): #{lead['hook']}" unless lead["news"]

      "- **#{lead['company']}** (#{lead.dig('news', 'published_on')}): #{lead.dig('news', 'headline')}"
    end

    def summary(batch, since, payload, dropped, response, dry_run)
      out = [ "# #{name.capitalize.tr('-', ' ')} #{batch}", "",
              "- Events since: #{since.iso8601}",
              "- Leads found: #{payload['leads'].size}; news on existing leads: #{payload['news'].size}" ]
      if dry_run
        out << "- Dry run: nothing was read from or posted to CW Outreach."
      else
        out << "- CW Outreach: #{response['leads_created'].to_i} lead(s) created, " \
               "#{response['leads_existing'].to_i} already there, #{response['contacts_created'].to_i} contact(s), " \
               "#{response['news_created'].to_i} news created, #{response['news_existing'].to_i} news already there" \
               "#{response['duplicate'] ? ' (a repeat batch_id: nothing saved)' : ''}"
        unmatched = Array(response["news_unmatched"])
        out << "- News with no matching lead: #{unmatched.join('; ')}" unless unmatched.empty?
      end
      out += [ "", "## New leads", "" ]
      out += payload["leads"].map { |l| lead_line(l) }
      out += [ "", "## News on existing leads", "" ]
      out += payload["news"].map { |n| "- **#{n['company']}** (#{n['published_on']}): #{n['headline']}" }
      out += [ "", "## Dropped by the runner", "", *dropped.map { |d| "- #{d}" } ] unless dropped.empty?
      "#{out.join("\n")}\n"
    end
  end

  # ---------------------------------------------------------------- launchd
  # `bin/lead-sweep install|uninstall|status` (LeadJob::LaunchAgent has the how).
  class LaunchAgent < LeadJob::LaunchAgent
    def initialize(home: Dir.home, **options)
      super(label: LABEL, script: "lead-sweep", template: "#{LABEL}.plist", schedule: "Sundays 18:00 local",
            run_log: LeadSweep.log_path(ENV, home: home), home: home, **options)
    end
  end
end
