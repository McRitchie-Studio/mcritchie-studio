# frozen_string_literal: true

require "base64"
require "cgi"
require "fileutils"
require "json"
require "net/http"
require "open3"
require "time"
require "tmpdir"
require "uri"
require_relative "http_retry"

# bin/outlook — read Commercial Welding's Microsoft 365 mail from a terminal,
# app-only through Microsoft Graph (docs/agents/modules/outlook.md).
#
# READ ONLY BY CONSTRUCTION. The one POST this file makes is the
# client-credentials token request to login.microsoftonline.com; every Graph
# call goes through #graph_get, which refuses any URL outside Graph v1.0. The
# Entra app ("Welding Agents API") holds only read permissions, so Microsoft
# refuses a write as well; the refusal here is the second wall, not the first.
#
# The keys come from 1Password through bin/secret (cache first), item
# `studio-applications/microsoft.industries.applications`: `client-id` and
# `secret-value`. No value is printed, logged or written to disk.
#
# The app's Mail.Read grant covers EVERY mailbox in the tenant. MAILBOXES is
# the policy wall: the CLI reads only the mailboxes Alex McRitchie named.
# Adding one is a reviewed change to this list, never a flag.
#
# Pure Ruby, no Rails. Two seams for tests: OutlookCli.http (the transport:
# (method, url, headers, body) -> [status, body]) and OutlookCli.secret
# ((field) -> value). bin/outlook also honours OUTLOOK_STAND_IN, a JSON route
# file for the process-level test (test/commands/outlook_command_test.rb).
module OutlookCli
  TENANT = "commercialweldingusa.com"
  MAILBOXES = %w[amcritchie@commercialweldingusa.com accounting@commercialweldingusa.com].freeze
  DEFAULT_MAILBOX = MAILBOXES.first
  VAULT = "studio-applications"
  ITEM = "microsoft.industries.applications"
  LOGIN_HOST = "https://login.microsoftonline.com"
  GRAPH = "https://graph.microsoft.com/v1.0"
  SCOPE = "https://graph.microsoft.com/.default"
  REQUIRED_ROLES = %w[Mail.Read].freeze
  FOLDERS = %w[inbox sentitems drafts deleteditems archive junkemail].freeze
  LIST_FIELDS = "id,conversationId,receivedDateTime,from,toRecipients,ccRecipients,subject,hasAttachments,isRead,bodyPreview"
  MAX_TOP = 50

  Error = Class.new(StandardError)

  USAGE = <<~TEXT
    usage: bin/outlook <verb> [args] [--mailbox ADDR] [--json]

      latest [-n N] [--folder inbox|sentitems|…]   newest messages, newest first (default 5, inbox)
      read ID [--links]                            one message in full (text body)
      thread ID [--links] [--full]                 every message in ID's conversation, oldest first,
                                                   each without its quoted history unless --full
      search 'QUERY' [-n N]                        Outlook search (from:, subject:, words)
      attachments ID [--save [DIR]]                list a message's attachments; --save writes them
      mailboxes                                    the mailboxes this CLI may read, with counts
      doctor                                       keys, token roles, a read per mailbox, secret expiry

    Mailboxes: #{MAILBOXES.join(', ')} (default #{DEFAULT_MAILBOX}).
    Read only. Detail: docs/agents/modules/outlook.md
    Exit: 0 ok · 1 the read failed or doctor found a problem · 2 usage.
  TEXT

  class << self
    attr_writer :http, :secret, :out

    def http = @http ||= method(:net_http)
    def secret = @secret ||= method(:bin_secret)
    def out = @out ||= $stdout

    def reset!
      @http = @secret = @out = nil
      @token = nil
    end
  end

  module_function

  def default_options = { mailbox: DEFAULT_MAILBOX, top: 5, folder: "inbox", json: false, links: false, full: false, save: nil }

  def run(verb, args, opts)
    mailbox = check_mailbox!(opts[:mailbox])
    case verb
    when "latest" then print_list(latest(mailbox, folder: opts[:folder], top: opts[:top]), opts)
    when "read" then print_messages([message(mailbox, need!(args, "ID"))], opts)
    when "thread" then print_messages(thread(mailbox, need!(args, "ID")), opts.merge(trim: !opts[:full]))
    when "search" then print_list(search(mailbox, need!(args, "QUERY"), top: opts[:top]), opts)
    when "attachments" then print_attachments(mailbox, need!(args, "ID"), opts)
    when "mailboxes" then print_mailboxes(opts)
    when "doctor" then return doctor
    else
      warn "bin/outlook: unknown verb #{verb.inspect}\n\n#{USAGE}"
      return 2
    end
    0
  rescue Error => e
    warn "bin/outlook: #{e.message}"
    1
  end

  # ── reads ────────────────────────────────────────────────────────────────

  def latest(mailbox, folder: "inbox", top: 5)
    raise Error, "--folder must be one of #{FOLDERS.join(', ')}" unless FOLDERS.include?(folder)

    query = { "$top" => clamp(top), "$orderby" => "receivedDateTime desc", "$select" => LIST_FIELDS }
    graph_get("#{user(mailbox)}/mailFolders/#{folder}/messages?#{encode(query)}").fetch("value", [])
  end

  def message(mailbox, id)
    graph_get("#{user(mailbox)}/messages/#{CGI.escape(id)}?#{encode('$select' => "#{LIST_FIELDS},body")}", text_body: true)
  end

  # Graph refuses $orderby beside a conversationId filter (InefficientFilter),
  # so the sort happens here.
  def thread(mailbox, id)
    conversation = message(mailbox, id).fetch("conversationId")
    escaped = conversation.gsub("'", "''")
    query = { "$filter" => "conversationId eq '#{escaped}'", "$top" => MAX_TOP, "$select" => "#{LIST_FIELDS},body" }
    graph_get("#{user(mailbox)}/messages?#{encode(query)}", text_body: true)
      .fetch("value", []).sort_by { |m| m["receivedDateTime"].to_s }
  end

  # $search answers by relevance and refuses $orderby; sort newest first here.
  def search(mailbox, text, top: 10)
    query = { "$search" => %("#{text.delete('"')}"), "$top" => clamp(top), "$select" => LIST_FIELDS }
    graph_get("#{user(mailbox)}/messages?#{encode(query)}").fetch("value", [])
      .sort_by { |m| m["receivedDateTime"].to_s }.reverse
  end

  def attachments(mailbox, id)
    graph_get("#{user(mailbox)}/messages/#{CGI.escape(id)}/attachments").fetch("value", [])
  end

  def mailbox_counts(mailbox)
    graph_get("#{user(mailbox)}/mailFolders/inbox?#{encode('$select' => 'totalItemCount,unreadItemCount')}")
  end

  # ── doctor ───────────────────────────────────────────────────────────────

  def doctor
    problems = []
    roles = token_roles
    say "keys: client-id and secret-value read from #{VAULT}/#{ITEM}"
    say "token: OK, roles #{roles.sort.join(', ')}"
    missing = REQUIRED_ROLES - roles
    problems << "token lacks #{missing.join(', ')}: grant admin consent in Entra (docs/agents/modules/outlook.md)" if missing.any?
    extra = roles.grep(/Write|Send|ReadWrite/)
    problems << "token carries write roles #{extra.join(', ')}: this app must stay read only; remove them in Entra" if extra.any?
    MAILBOXES.each do |box|
      newest = latest(box, top: 1).first
      say "#{box}: read OK, newest #{newest ? local_time(newest['receivedDateTime']) : '(empty inbox)'}"
    rescue Error => e
      problems << "#{box}: #{e.message}"
    end
    expiry_note(problems)
    problems.each { |p| say "PROBLEM: #{p}" }
    say(problems.empty? ? "doctor: all clear" : "doctor: #{problems.size} problem(s)")
    problems.empty? ? 0 : 1
  rescue Error => e
    say "PROBLEM: #{e.message}"
    1
  end

  def expiry_note(problems)
    raw = begin
      read_secret("secret-expires")
    rescue Error
      ""
    end
    return problems << "secret-expires is blank in #{ITEM}: record the client secret's expiry date (YYYY-MM-DD)" if raw.empty?

    days = (Date.parse(raw) - Date.today).to_i
    say "secret: expires #{raw} (#{days} days)"
    problems << "client secret expires in #{days} days: rotate it (docs/agents/modules/outlook.md)" if days < 30
  rescue Date::Error
    problems << "secret-expires #{raw.inspect} is not a date (YYYY-MM-DD)"
  end

  # ── Graph and the token ──────────────────────────────────────────────────

  def graph_get(url, text_body: false)
    url = "#{GRAPH}#{url}" if url.start_with?("/")
    raise Error, "refusing a URL outside Microsoft Graph v1.0: #{url}" unless url.start_with?("#{GRAPH}/")

    headers = { "Authorization" => "Bearer #{access_token}", "Accept" => "application/json" }
    headers["Prefer"] = 'outlook.body-content-type="text"' if text_body
    status, body = OutlookCli.http.call("GET", url, headers, nil)
    json = parse(body)
    return json if status.to_i.between?(200, 299)

    detail = json.dig("error", "message") || json.dig("error", "code") || "no detail"
    hint = status.to_i == 403 ? " (is Mail.Read granted with admin consent? bin/outlook doctor)" : ""
    raise Error, "Graph answered HTTP #{status}: #{detail}#{hint}"
  end

  def access_token
    @token ||= fetch_token
  end

  def token_roles
    payload = access_token.split(".")[1].to_s
    claims = parse(Base64.urlsafe_decode64(payload + ("=" * ((4 - (payload.size % 4)) % 4))))
    Array(claims["roles"])
  rescue ArgumentError
    raise Error, "the token is not a readable JWT"
  end

  def fetch_token
    form = { "client_id" => read_secret("client-id"), "client_secret" => read_secret("secret-value"),
             "grant_type" => "client_credentials", "scope" => SCOPE }
    status, body = OutlookCli.http.call("POST", "#{LOGIN_HOST}/#{TENANT}/oauth2/v2.0/token",
                                        { "Content-Type" => "application/x-www-form-urlencoded" }, URI.encode_www_form(form))
    json = parse(body)
    return json["access_token"] if status.to_i == 200 && json["access_token"]

    first = json["error_description"].to_s.lines.first.to_s.strip
    raise Error, "Microsoft refused the token (HTTP #{status} #{json['error']}): #{first}"
  end

  def read_secret(field)
    value = OutlookCli.secret.call(field).to_s.strip
    raise Error, "#{VAULT}/#{ITEM} field #{field.inspect} is empty" if value.empty?

    value
  end

  def bin_secret(field)
    bin = ENV["OUTLOOK_SECRET_BIN"] || File.expand_path("../secret", __dir__)
    value, err, status = Open3.capture3(bin, VAULT, ITEM, field)
    raise Error, "bin/secret could not read #{ITEM} #{field}: #{err.lines.last.to_s.strip}" unless status.success?

    value
  end

  def net_http(method, url, headers, body)
    uri = URI(url)
    request = method == "POST" ? Net::HTTP::Post.new(uri) : Net::HTTP::Get.new(uri)
    headers.each { |k, v| request[k] = v }
    request.body = body if body
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 10, read_timeout: 30) do |h|
      HttpRetry.call { h.request(request) }
    end
    [response.code.to_i, response.body.to_s]
  rescue SocketError, SystemCallError, Net::OpenTimeout, Net::ReadTimeout => e
    raise Error, "cannot reach #{uri.host}: #{e.class}: #{e.message}"
  end

  # ── output ───────────────────────────────────────────────────────────────

  def print_list(messages, opts)
    return say(JSON.pretty_generate(messages)) if opts[:json]
    return say("(no messages)") if messages.empty?

    messages.each do |m|
      flags = [m["isRead"] == false ? "unread" : nil, m["hasAttachments"] ? "attachments" : nil].compact
      say "#{local_time(m['receivedDateTime'])}  #{sender(m)}"
      say "  #{m['subject'].to_s.strip.empty? ? '(no subject)' : m['subject']}#{flags.any? ? "  [#{flags.join(', ')}]" : ''}"
      say "  #{visible(m['bodyPreview']).gsub(/\s+/, ' ').strip[0, 160]}"
      say "  id: #{m['id']}"
      say ""
    end
  end

  def print_messages(messages, opts)
    return say(JSON.pretty_generate(messages)) if opts[:json]

    messages.each_with_index do |m, i|
      say "─" * 72 if i.positive?
      say "Date:    #{local_time(m['receivedDateTime'])}"
      say "From:    #{sender(m)}"
      say "To:      #{addresses(m['toRecipients'])}"
      say "Cc:      #{addresses(m['ccRecipients'])}" if Array(m["ccRecipients"]).any?
      say "Subject: #{m['subject']}"
      say "Attachments: yes (bin/outlook attachments ID)" if m["hasAttachments"]
      say "Id:      #{m['id']}"
      say ""
      body = clean_body(m.dig("body", "content"), links: opts[:links])
      say(opts[:trim] ? without_quoted(body) : body)
    end
  end

  def print_attachments(mailbox, id, opts)
    files = attachments(mailbox, id)
    return say(JSON.pretty_generate(files.map { |f| f.except("contentBytes") })) if opts[:json] && !opts[:save]
    return say("(no attachments)") if files.empty?

    dir = save_dir(opts[:save], id) if opts[:save]
    files.each do |f|
      line = "#{f['name']}  #{f['contentType']}  #{f['size']} bytes"
      if dir && f["contentBytes"]
        path = File.join(dir, safe_name(f["name"]))
        File.binwrite(path, Base64.decode64(f["contentBytes"]))
        line += "  → #{path}"
      elsif dir
        line += "  (not a file attachment; not saved)"
      end
      say line
    end
  end

  def print_mailboxes(opts)
    rows = MAILBOXES.map { |box| { "mailbox" => box }.merge(mailbox_counts(box).slice("totalItemCount", "unreadItemCount")) }
    return say(JSON.pretty_generate(rows)) if opts[:json]

    rows.each { |r| say "#{r['mailbox']}  inbox #{r['totalItemCount']} (#{r['unreadItemCount']} unread)" }
  end

  # ── helpers ──────────────────────────────────────────────────────────────

  def check_mailbox!(mailbox)
    box = mailbox.to_s.strip.downcase
    return box if MAILBOXES.include?(box)

    raise Error, "#{mailbox.inspect} is not a mailbox this CLI may read (#{MAILBOXES.join(', ')}); " \
                 "adding one is a reviewed change to OutlookCli::MAILBOXES"
  end

  def need!(args, name)
    value = args.first.to_s.strip
    raise Error, "#{name} is required" if value.empty?

    value
  end

  def user(mailbox) = "/users/#{CGI.escape(mailbox)}"
  def encode(query) = URI.encode_www_form(query).gsub("+", "%20")
  def clamp(n) = n.to_i.clamp(1, MAX_TOP)

  def parse(body)
    JSON.parse(body.to_s.empty? ? "{}" : body)
  rescue JSON::ParserError
    {}
  end

  def sender(m)
    name = m.dig("from", "emailAddress", "name")
    addr = m.dig("from", "emailAddress", "address")
    name && addr && name != addr ? "#{name} <#{addr}>" : (addr || name || "(unknown sender)")
  end

  def addresses(list) = Array(list).map { |r| r.dig("emailAddress", "address") }.compact.join(", ")

  def local_time(iso)
    Time.iso8601(iso.to_s).getlocal.strftime("%a %Y-%m-%d %H:%M %Z")
  rescue ArgumentError
    iso.to_s
  end

  # Text bodies carry every tracking link as "<https://…>" and invisible
  # preheader padding; drop both unless --links.
  def clean_body(text, links: false)
    body = text.to_s.delete("\r").gsub(/[͏​-‍⁠﻿]/, "")
    body = body.gsub(/<https?:[^>\s]+>/, "") unless links
    body.gsub(/[ \t]+\n/, "\n").gsub(/\n{3,}/, "\n\n").strip
  end

  # In a thread every reply repeats the history below it. Cut at the first
  # quoted header (Outlook's rule line + From:, "-----Original Message-----",
  # Gmail's "On … wrote:") so each message shows only what it added.
  QUOTE_START = /^(?:_{8,}\s*\n\s*From:|-{3,}\s*Original Message\s*-{3,}|From: .+\n\s*Sent: |On .{4,160} wrote:\s*$)/

  def without_quoted(body)
    cut = body.index(QUOTE_START)
    return body unless cut

    added = body[0...cut].rstrip
    added.empty? ? "[no new text above the quoted history: --full shows it]" : "#{added}\n\n[quoted history trimmed: --full keeps it]"
  end

  # Marketing mail pads its preheader with invisible characters.
  def visible(text) = text.to_s.gsub(/[\u00ad\u034f\u200b-\u200d\u2060\ufeff]/, "")

  def save_dir(choice, id)
    dir = choice == :default ? File.join(Dir.tmpdir, "outlook", id.gsub(/[^A-Za-z0-9]/, "")[-16, 16].to_s) : choice
    FileUtils.mkdir_p(dir)
    dir
  end

  def safe_name(name)
    base = File.basename(name.to_s).gsub(/[^\w.\- ]/, "_").strip
    base.empty? || base.start_with?(".") ? "attachment#{base}" : base
  end

  def say(line = "") = OutlookCli.out.puts(line)
end
