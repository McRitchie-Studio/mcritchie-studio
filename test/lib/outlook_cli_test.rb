# frozen_string_literal: true

# [unit] bin/lib/outlook_cli.rb — the agents' read-only Outlook reader
# (docs/agents/modules/outlook.md). No network, no 1Password: OutlookCli.http
# and OutlookCli.secret are fakes, and every address, id and body is invented
# except the two mailbox names the CLI is pinned to.
#
#   ruby -Itest test/lib/outlook_cli_test.rb

require "minitest/autorun"
require "base64"
require "json"
require "stringio"
require "tmpdir"
require "uri"
require_relative "../../bin/lib/outlook_cli"

class OutlookCliTest < Minitest::Test
  BOX = "accounting@commercialweldingusa.com"
  SECRETS = { "client-id" => "11111111-2222-3333-4444-555555555555", "secret-value" => "inv~ented-secret",
              "secret-expires" => (Date.today + 200).iso8601 }.freeze

  def jwt(roles) = "h.#{Base64.urlsafe_encode64(JSON.generate(roles: roles), padding: false)}.s"

  def setup
    OutlookCli.reset!
    @calls = []
    @routes = {}
    @roles = %w[Mail.Read User.Read.All]
    @secrets = SECRETS.dup
    OutlookCli.secret = ->(field) { @secrets.fetch(field) { raise OutlookCli::Error, "no field #{field}" } }
    OutlookCli.http = lambda do |method, url, headers, body|
      @calls << { method:, url:, headers:, body: }
      next [200, JSON.generate(access_token: jwt(@roles))] if url.include?("/oauth2/v2.0/token")

      path = url.delete_prefix(OutlookCli::GRAPH)
      match = @routes.keys.find { |k| path.start_with?(k) }
      match ? @routes[match] : [404, JSON.generate(error: { message: "no route #{path}" })]
    end
    @out = StringIO.new
    OutlookCli.out = @out
  end

  def teardown = OutlookCli.reset!

  def msg(id, at, subject: "Subject #{id}", body: nil, from: "vendor@example.test")
    { "id" => id, "conversationId" => "conv1", "receivedDateTime" => at, "subject" => subject,
      "from" => { "emailAddress" => { "name" => "Vendor", "address" => from } },
      "toRecipients" => [{ "emailAddress" => { "address" => BOX } }], "bodyPreview" => "preview #{id}",
      "isRead" => false, "hasAttachments" => false, "body" => { "content" => body.to_s } }
  end

  def graph_calls = @calls.reject { |c| c[:url].include?("/oauth2/") }

  # ── the token ──

  def test_token_request_is_client_credentials_on_the_tenant
    @routes["/users/"] = [200, JSON.generate(value: [])]
    OutlookCli.latest(BOX)
    token = @calls.first
    assert_equal "POST", token[:method]
    assert_equal "https://login.microsoftonline.com/commercialweldingusa.com/oauth2/v2.0/token", token[:url]
    form = URI.decode_www_form(token[:body]).to_h
    assert_equal "client_credentials", form["grant_type"]
    assert_equal "https://graph.microsoft.com/.default", form["scope"]
    assert_equal SECRETS["client-id"], form["client_id"]
  end

  def test_token_is_fetched_once_per_process
    @routes["/users/"] = [200, JSON.generate(value: [])]
    OutlookCli.latest(BOX)
    OutlookCli.latest(BOX)
    assert_equal 1, @calls.count { |c| c[:url].include?("/oauth2/") }
  end

  def test_a_refused_token_names_microsofts_reason_without_the_secret
    OutlookCli.http = ->(*) { [401, JSON.generate(error: "invalid_client", error_description: "AADSTS7000215: Invalid client secret provided.\nTrace ID: x")] }
    error = assert_raises(OutlookCli::Error) { OutlookCli.latest(BOX) }
    assert_match(/AADSTS7000215/, error.message)
    refute_match(/inv~ented/, error.message)
    refute_match(/Trace ID/, error.message)
  end

  def test_an_empty_secret_field_is_refused_before_any_request
    @secrets["secret-value"] = "  "
    assert_raises(OutlookCli::Error) { OutlookCli.latest(BOX) }
    assert_empty @calls
  end

  # ── read only, Graph only ──

  def test_every_graph_call_is_a_get_with_a_bearer_token
    @routes["/users/"] = [200, JSON.generate(value: [msg("m1", "2026-11-28T17:00:00Z")])]
    OutlookCli.latest(BOX)
    OutlookCli.search(BOX, "invoice")
    OutlookCli.attachments(BOX, "m1")
    assert(graph_calls.all? { |c| c[:method] == "GET" })
    assert(graph_calls.all? { |c| c[:headers]["Authorization"].start_with?("Bearer h.") })
  end

  def test_a_url_outside_graph_is_refused
    error = assert_raises(OutlookCli::Error) { OutlookCli.graph_get("https://evil.example/v1.0/users") }
    assert_match(/outside Microsoft Graph/, error.message)
    assert_empty @calls
  end

  def test_a_mailbox_outside_the_list_is_refused
    assert_equal 1, OutlookCli.run("latest", [], OutlookCli.default_options.merge(mailbox: "crew@commercialweldingusa.com"))
    assert_empty @calls
  end

  def test_mailbox_names_are_matched_case_insensitively
    assert_equal BOX, OutlookCli.check_mailbox!("Accounting@CommercialWeldingUSA.com")
  end

  # ── URL building ──

  def test_latest_asks_for_the_newest_in_the_folder
    @routes["/users/"] = [200, JSON.generate(value: [])]
    OutlookCli.latest(BOX, folder: "sentitems", top: 3)
    url = graph_calls.last[:url]
    assert_includes url, "/users/accounting%40commercialweldingusa.com/mailFolders/sentitems/messages?"
    assert_includes url, "%24top=3"
    assert_includes url, "%24orderby=receivedDateTime%20desc"
    refute_includes url, "+"
  end

  def test_latest_refuses_an_unknown_folder_and_clamps_top
    assert_raises(OutlookCli::Error) { OutlookCli.latest(BOX, folder: "../../me") }
    @routes["/users/"] = [200, JSON.generate(value: [])]
    OutlookCli.latest(BOX, top: 5000)
    assert_includes graph_calls.last[:url], "%24top=50"
  end

  def test_read_escapes_the_id_and_asks_for_a_text_body
    @routes["/users/"] = [200, JSON.generate(msg("a/b+c=", "2026-11-28T17:00:00Z"))]
    OutlookCli.message(BOX, "a/b+c=")
    call = graph_calls.last
    assert_includes call[:url], "/messages/a%2Fb%2Bc%3D?"
    assert_equal 'outlook.body-content-type="text"', call[:headers]["Prefer"]
  end

  def test_thread_filters_on_the_conversation_and_sorts_oldest_first
    @routes["/users/accounting%40commercialweldingusa.com/messages/m2"] = [200, JSON.generate(msg("m2", "2026-11-25T20:00:00Z").merge("conversationId" => "c'1"))]
    @routes["/users/accounting%40commercialweldingusa.com/messages?"] =
      [200, JSON.generate(value: [msg("m2", "2026-11-25T20:00:00Z"), msg("m1", "2026-11-18T14:00:00Z")])]
    thread = OutlookCli.thread(BOX, "m2")
    assert_equal %w[m1 m2], thread.map { |m| m["id"] }
    assert_includes URI.decode_www_form_component(graph_calls.last[:url]), "conversationId eq 'c''1'"
  end

  def test_search_quotes_the_query_and_sorts_newest_first
    @routes["/users/"] = [200, JSON.generate(value: [msg("old", "2026-01-01T00:00:00Z"), msg("new", "2026-11-01T00:00:00Z")])]
    found = OutlookCli.search(BOX, 'from:"techforward" invoice')
    assert_equal %w[new old], found.map { |m| m["id"] }
    assert_includes URI.decode_www_form_component(graph_calls.last[:url]), '$search="from:techforward invoice"'
  end

  def test_a_403_points_at_the_consent
    @routes["/users/"] = [403, JSON.generate(error: { code: "ErrorAccessDenied", message: "Access is denied." })]
    error = assert_raises(OutlookCli::Error) { OutlookCli.latest(BOX) }
    assert_match(/HTTP 403: Access is denied.*admin consent/, error.message)
  end

  # ── output ──

  def test_latest_prints_one_block_per_message_with_its_id
    @routes["/users/"] = [200, JSON.generate(value: [msg("m1", "2026-11-28T17:12:21Z").merge("bodyPreview" => "Hi͏­ there")])]
    assert_equal 0, OutlookCli.run("latest", [], OutlookCli.default_options.merge(mailbox: BOX))
    text = @out.string
    assert_includes text, "Vendor <vendor@example.test>"
    assert_includes text, "Subject m1  [unread]"
    assert_includes text, "  Hi there"
    assert_includes text, "id: m1"
  end

  def test_json_prints_graphs_json
    @routes["/users/"] = [200, JSON.generate(value: [msg("m1", "2026-11-28T17:12:21Z")])]
    OutlookCli.run("latest", [], OutlookCli.default_options.merge(json: true))
    assert_equal "m1", JSON.parse(@out.string).first["id"]
  end

  def test_clean_body_drops_tracking_links_unless_asked
    body = "Pay now<https://track.example/abc>\r\n\n\n\nThanks"
    assert_equal "Pay now\n\nThanks", OutlookCli.clean_body(body)
    assert_includes OutlookCli.clean_body(body, links: true), "<https://track.example/abc>"
  end

  def test_thread_view_trims_quoted_history
    body = "Great, thanks.\n\n________________________________\nFrom: Vendor <v@example.test>\nSent: Monday\nold text"
    assert_equal "Great, thanks.\n\n[quoted history trimmed: --full keeps it]", OutlookCli.without_quoted(body)
    assert_match(/no new text/, OutlookCli.without_quoted("________________________________\nFrom: X\nSent: Y"))
    assert_equal "no quote here", OutlookCli.without_quoted("no quote here")
  end

  def test_attachments_save_with_safe_names
    content = Base64.strict_encode64("%PDF-1.4 invented")
    @routes["/users/"] = [200, JSON.generate(value: [
      { "name" => "../../etc/Invoice 5203.pdf", "contentType" => "application/pdf", "size" => 17, "contentBytes" => content },
      { "name" => "linked", "contentType" => "message/rfc822", "size" => 9 }
    ])]
    Dir.mktmpdir do |dir|
      assert_equal 0, OutlookCli.run("attachments", ["m1"], OutlookCli.default_options.merge(save: dir))
      assert_equal "%PDF-1.4 invented", File.binread(File.join(dir, "Invoice 5203.pdf"))
      assert_equal ["Invoice 5203.pdf"], Dir.children(dir)
      assert_includes @out.string, "not a file attachment"
    end
  end

  # ── doctor ──

  def test_doctor_is_clear_with_mail_read_and_a_far_expiry
    @routes["/users/"] = [200, JSON.generate(value: [msg("m1", "2026-11-28T17:12:21Z")])]
    assert_equal 0, OutlookCli.doctor
    assert_includes @out.string, "doctor: all clear"
  end

  def test_doctor_flags_a_missing_role_a_write_role_and_a_near_expiry
    @roles = %w[User.Read.All Mail.ReadWrite]
    @secrets["secret-expires"] = (Date.today + 10).iso8601
    @routes["/users/"] = [200, JSON.generate(value: [])]
    assert_equal 1, OutlookCli.doctor
    text = @out.string
    assert_match(/lacks Mail.Read/, text)
    assert_match(/write roles Mail.ReadWrite/, text)
    assert_match(/expires in 10 days/, text)
  end

  def test_doctor_flags_a_blank_expiry
    @secrets.delete("secret-expires")
    @routes["/users/"] = [200, JSON.generate(value: [])]
    assert_equal 1, OutlookCli.doctor
    assert_match(/secret-expires is blank/, @out.string)
  end

  # THE WRITE BAN, as a property of the source: the app holds no write
  # permission, and this file keeps a future edit from adding a call that
  # would need one. The one POST is the token request.
  def test_the_source_makes_no_graph_write
    source = %w[bin/lib/outlook_cli.rb bin/outlook].map { |f| File.read(File.expand_path("../../#{f}", __dir__)) }.join("\n")
    %r{/(sendMail|reply|replyAll|forward|createReply|createForward|move|copy|send)\b}.then do |writes|
      refute_match writes, source.gsub(/^\s*#.*$/, ""), "a Graph write path in the Outlook reader"
    end
    refute_match(/Net::HTTP::(Patch|Put|Delete)/, source)
    assert_equal 1, source.scan("Net::HTTP::Post").size
    assert_equal 1, source.scan(/http\.call\("POST"/).size
  end

  def test_unknown_verb_is_usage
    assert_equal 2, OutlookCli.run("send", [], OutlookCli.default_options)
  end
end
