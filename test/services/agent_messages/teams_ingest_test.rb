require "test_helper"
require_relative "../../support/agent_message_fixtures"
require_relative "../../support/teams_fixtures"

# [unit] AgentMessages::TeamsIngest: one Teams message activity becomes one
# AgentMessage per soul it is for, once (dedupe on channel + activity id); the
# bot's own <at> mention is stripped before routing; bot-authored activities,
# another tenant's, and every type but message are dropped; the thread key is
# the channel thread's root; routing, clearance and fan-out are Slack's, shared;
# the owner is linked by Entra object id; install events record conversation
# references.
class AgentMessagesTeamsIngestTest < ActiveSupport::TestCase
  include AgentMessageFixtures
  include TeamsFixtures

  def ingest(routes = teams_routes, answerers: AgentMessages::Answerers.current)
    AgentMessages::TeamsIngest.new(routes: routes, answerers: answerers)
  end

  test "[unit] a channel message to Avi is stored once with the thread root, the reference a reply needs, and the person" do
    row = ingest.call(teams_activity(text: "Avi, what shipped?", id: "1761900000001"))

    assert_equal [ "teams", "#{CHANNEL}:1761900000001", "avi", "name", "received" ],
                 [ row.channel, row.external_id, row.soul_slug, row.routed_by, row.status ]
    assert_equal [ TENANT, CHANNEL, "teams:#{CHANNEL}:1761900000001" ], [ row.guild_id, row.channel_ref, row.thread_key ]
    assert_equal "Avi, what shipped?", row.content
    assert_equal "Pat Member", row.author_name
    env = row.envelope
    assert_equal [ SERVICE_URL, "#{CHANNEL};messageid=1761900000001", "1761900000001", "channel", TEAM ],
                 env.values_at("service_url", "conversation_id", "activity_id", "conversation_type", "team_id")
    assert_equal "teams", row.person.identities.sole.platform
    assert_equal %w[received routed], row.events.order(:id).pluck(:kind)
    assert_equal "teams-events", row.events.order(:id).first.actor

    assert_no_difference -> { AgentMessage.count } do
      assert_equal row, ingest.call(teams_activity(text: "Avi, what shipped?", id: "1761900000001")), "a retried delivery"
    end
    assert TeamsConversation.installed.exists?(conversation_id: CHANNEL), "a message refreshes the reference"
  end

  test "[unit] the same activity id in another channel is another message (dedupe is per channel + id)" do
    ingest.call(teams_activity(id: "42"))
    other = ingest.call(teams_activity(id: "42", channel: "19:other0000000000000000000000000@thread.tacv2"))

    assert other
    assert_equal 2, AgentMessage.where(channel: "teams").count
  end

  test "[unit] the bot's own <at> mention is stripped before routing; a bare mention goes to the mention soul" do
    named = ingest.call(teams_activity(text: "Avi, is QA green?", id: "1", mention_bot: true))
    assert_equal [ "avi", "name", "Avi, is QA green?" ], [ named.soul_slug, named.routed_by, named.content ]

    bare = ingest.call(teams_activity(text: "what is on today?", id: "2", mention_bot: true))
    assert_equal [ "alex", "mention" ], [ bare.soul_slug, bare.routed_by ]
    assert_equal({ "matched" => "app mention", "soul" => "alex", "routed_by" => "mention" },
                 bare.events.find_by(kind: "routed").detail)
  end

  test "[unit] another person's <at> mention is kept as @Name, and HTML a formatted message carries is reduced to text" do
    act = teams_activity(text: "<p><at>Avi</at> look at <b>this</b> &amp; that</p>", id: "3")
    act["entities"] = [ { "type" => "mention", "text" => "<at>Avi</at>", "mentioned" => { "id" => "29:avi-person", "name" => "Avi" } } ]
    row = ingest.call(act)

    assert_equal "@Avi look at this & that", row.content
    assert_equal "avi", row.soul_slug, "@Avi opens the message"
    assert_equal [ "29:avi-person" ], row.mentions["users"]
  end

  test "[unit] bot-authored activities, other tenants, unconfigured tenants and non-message types are never stored" do
    bot = teams_activity(id: "b1")
    bot["from"] = { "id" => "28:#{APP_ID}", "name" => "McRitchie Agents", "aadObjectId" => "x" }
    other_bot = teams_activity(id: "b2")
    other_bot["from"] = { "id" => "28:another-bot", "aadObjectId" => "y", "role" => "bot" }
    other_tenant = teams_activity(id: "t1")
    other_tenant["channelData"]["tenant"]["id"] = "someone-else"
    other_tenant["conversation"]["tenantId"] = "someone-else"
    edit = teams_activity(id: "e1").merge("type" => "messageUpdate")
    not_teams = teams_activity(id: "w1").merge("channelId" => "webchat")

    assert_no_difference -> { AgentMessage.count } do
      [ bot, other_bot, other_tenant, edit, not_teams, teams_activity(id: "x1", text: "  ") ].each { |a| assert_nil ingest.call(a) }
      assert_nil ingest(AgentMessages::TeamsRoutes.new({})).call(teams_activity(id: "n1")), "no tenant configured"
    end
  end

  test "[unit] a reply in a channel thread keeps the thread's soul; the thread key is the root's" do
    root = ingest.call(teams_activity(text: "Mason, the release?", id: "100"))
    reply = ingest.call(teams_activity(text: "and the hub?", id: "101", root: "100"))

    assert_equal "teams:#{CHANNEL}:100", reply.thread_key
    assert_equal [ "mason", "thread" ], [ reply.soul_slug, reply.routed_by ]
    assert_equal root.thread_key, reply.thread_key
  end

  test "[unit] several souls named fan out, one row each, in one thread, sharing envelope.fan" do
    primary = ingest.call(teams_activity(text: "Avi and Mason, status?", id: "200"))
    rows = AgentMessage.where(channel: "teams").order(:id)

    assert_equal %w[avi mason], rows.map(&:soul_slug)
    assert_equal [ "#{CHANNEL}:200", "#{CHANNEL}:mason:200" ], rows.map(&:external_id)
    assert_equal [ primary.external_id ] * 2, rows.map { |r| r.envelope["fan"] }
    assert_equal [ "200" ] * 2, rows.map { |r| r.envelope["activity_id"] }, "each sibling replies to the one activity"
    assert_equal 1, rows.map(&:thread_key).uniq.size
  end

  test "[unit] everyone fans to every served soul cleared in the channel" do
    routes = teams_routes(channels: { CHANNEL => { "name" => "turf-monster", "souls" => [ "turf_monster" ] } })
    ingest(routes).call(teams_activity(text: "Everyone, standup", id: "300"))

    assert_equal %w[alex avi mason turf_monster], AgentMessage.where(channel: "teams").pluck(:soul_slug).sort
  end

  test "[unit] clearance holds a soul not cleared in the channel, and a recognized-only soul is held as unanswerable" do
    routes = teams_routes(channels: { CHANNEL => { "name" => "cyvasse", "souls" => [] } })
    held = ingest(routes).call(teams_activity(text: "Turf, scores?", id: "400"))
    hank = ingest(routes).call(teams_activity(text: "Hank, the weld?", id: "401"))

    assert_equal [ "turf_monster", "held" ], [ held.soul_slug, held.status ]
    event = held.events.find_by(kind: "held")
    assert_equal "teams-clearance", event.actor
    assert_includes event.detail["reason"], "teams.channels"
    assert_equal "held", hank.status
    assert_includes hank.events.find_by(kind: "held").detail["reason"], "soul cannot answer yet"
  end

  test "[unit] the owner-only guard: the owner's Entra object id is linked by seed_owner!, so his messages are answered" do
    AgentMessages::Answerers.reset!
    AgentMessages::TeamsRoutes.current = teams_routes
    owner = AgentPerson.seed_owner!
    answerers = AgentMessages::Answerers.current

    mine = ingest(answerers: answerers).call(teams_activity(text: "Avi, hi", id: "500", from_aad: OWNER_AAD))
    theirs = ingest(answerers: answerers).call(teams_activity(text: "Avi, hi", id: "501"))

    assert_equal [ owner.id, "received" ], [ mine.person_id, mine.status ]
    assert_equal "held", theirs.status
  ensure
    AgentMessages::TeamsRoutes.reset!
  end

  test "[unit] a personal chat with the bot goes to the mention soul and is private" do
    row = ingest.call(teams_activity(text: "hello there", id: "600", channel: "a:personal-chat-1", conversation_type: "personal"))

    assert_equal [ "alex", "mention", "a:personal-chat-1", "teams:a:personal-chat-1:600" ],
                 [ row.soul_slug, row.routed_by, row.channel_ref, row.thread_key ]
    assert_equal({ "matched" => "direct message", "soul" => "alex", "routed_by" => "mention" }, row.events.find_by(kind: "routed").detail)
    assert AgentMessages::MemoryBundle.new(row).send(:private_channel?)
  end

  test "[unit] the install conversationUpdate stores a conversation reference; removal marks it removed; channelCreated adds one" do
    ref = ingest.call(teams_install_activity)

    assert_instance_of TeamsConversation, ref
    assert_equal [ CHANNEL, SERVICE_URL, TENANT, TEAM, "McRitchie Studio", "installed", OWNER_AAD ],
                 [ ref.conversation_id, ref.service_url, ref.tenant_id, ref.team_id, ref.team_name, ref.status,
                   ref.installed_by_aad_object_id ]
    assert_equal 0, AgentMessage.where(channel: "teams").count

    created = teams_install_activity.except("membersAdded")
    created["channelData"] = created["channelData"].merge("eventType" => "channelCreated",
                                                          "channel" => { "id" => "19:new@thread.tacv2", "name" => "rolio" })
    assert_equal "rolio", ingest.call(created).name

    removed = teams_install_activity.except("membersAdded").merge("membersRemoved" => [ { "id" => "28:#{APP_ID}" } ])
    ingest.call(removed)
    assert_equal "removed", ref.reload.status

    member = teams_install_activity.merge("membersAdded" => [ { "id" => "29:a-person" } ])
    assert_nil ingest.call(member), "a person joining stores nothing"
  end

  # FILES (AgentMessages::TeamsFiles): a personal chat upload, fetched once with
  # no token from a SharePoint host, typed from its bytes, stored on the private
  # service; everything else is skipped with a recorded reason.

  def with_files(calls = [], routes: teams_routes, &fetch)
    fetch ||= ->(_uri, io) { io.write(xlsx_bytes) }
    files = AgentMessages::TeamsFiles.new(fetcher: lambda { |uri, io|
      calls << uri.to_s
      fetch.call(uri, io)
    })
    AgentMessages::TeamsIngest.new(routes: routes, answerers: AgentMessages::Answerers.current, files: files)
  end

  def skipped(row) = row.envelope["files_skipped"]

  test "[unit] files: TeamsIngest attaches a file.download.info attachment to the message, and a file with no text is kept" do
    calls = []
    row = with_files(calls).call(teams_file_activity(teams_file("vendor form.xlsx")))

    assert_equal [ "", "alex", "mention", "received" ], [ row.content, row.soul_slug, row.routed_by, row.status ]
    blob = row.attachments.sole.blob
    assert_equal [ "vendor form.xlsx", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", "chat_private" ],
                 [ blob.filename.to_s, blob.content_type, blob.service_name ]
    assert_equal [ TENANT, PERSONAL_CHAT, "1761900000900", "1150D938-8870-4044-9F2C-5BBDEBA70C8C" ],
                 blob.metadata["teams"].values_at("tenant", "conversation", "activity", "file")
    assert blob.key.start_with?("teams/"), blob.key
    assert_nil skipped(row)
    assert_equal 1, calls.size
  end

  test "[unit] files: a retried delivery finds the row, and a retry after a lost row reuses the stored blob: one download" do
    calls = []
    activity = teams_file_activity(teams_file, text: "please fill this in")
    first = with_files(calls).call(activity)
    assert_equal first, with_files(calls).call(activity)
    first.destroy!
    again = with_files(calls).call(activity)

    assert_equal 1, calls.size
    assert_equal "form.xlsx", again.attachments.sole.blob.filename.to_s
    assert_equal 1, ActiveStorage::Blob.where("key LIKE ?", "teams/%").count
  end

  test "[unit] files: Office files (.xls .xlsx .doc .docx), a PDF and an image are accepted, each typed from its bytes" do
    kinds = { "a.xls" => [ xls_bytes, "application/vnd.ms-excel" ], "b.doc" => [ doc_bytes, "application/msword" ],
              "c.xlsx" => [ xlsx_bytes, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" ],
              "d.docx" => [ docx_bytes, "application/vnd.openxmlformats-officedocument.wordprocessingml.document" ],
              "e.pdf" => [ PDF_BYTES, "application/pdf" ], "f.png" => [ PNG_BYTES, "image/png" ] }
    files = kinds.keys.each_with_index.map { |name, n| teams_file(name, id: "ID-#{n}", url: "https://#{DOWNLOAD_HOST}/dl/#{name}?tempauth=t") }
    row = with_files { |uri, io| io.write(kinds.fetch(File.basename(uri.path)).first) }.call(teams_file_activity(*files, text: "six"))

    assert_nil skipped(row)
    assert_equal kinds.transform_values(&:last), row.attachments.to_h { |a| [ a.blob.filename.to_s, a.blob.content_type ] }
  end

  test "[unit] files: a download URL on a foreign host is refused and recorded, and nothing is fetched" do
    calls = []
    [ "https://evil.example/x.xlsx?tempauth=t", "http://#{DOWNLOAD_HOST}/x.xlsx?tempauth=t",
      "https://#{DOWNLOAD_HOST}.evil.example/x.xlsx?tempauth=t", "https://sharepoint.com/x.xlsx?tempauth=t",
      "https://evilsharepoint.com/x.xlsx?tempauth=t", "https://#{DOWNLOAD_HOST}:8443/x.xlsx?tempauth=t",
      "https://user:pw@#{DOWNLOAD_HOST}/x.xlsx?tempauth=t", "https://graph.microsoft.com/x?tempauth=t", "not a url", nil
    ].each_with_index do |url, n|
      file = teams_file("x.xlsx")
      file["content"]["downloadUrl"] = url
      row = with_files(calls).call(teams_file_activity(file, text: "look", id: "77#{n}"))

      assert_equal "received", row.status, url
      assert_not row.attachments.attached?, url
      assert_equal [ { "filename" => "x.xlsx", "reason" => AgentMessages::TeamsFiles::BAD_LINK } ], skipped(row), url
    end
    assert_empty calls
  end

  test "[unit] files: a URL with no tempauth is not fetched (Microsoft wants a file token from 2027-03-01) and is recorded" do
    calls = []
    row = with_files(calls).call(teams_file_activity(teams_file(url: "https://#{DOWNLOAD_HOST}/dl/form.xlsx?UniqueId=1")))

    assert_empty calls
    assert_equal [ { "filename" => "form.xlsx", "reason" => AgentMessages::TeamsFiles::NEEDS_TOKEN } ], skipped(row)
    assert_equal "", row.content, "the message is kept"
  end

  test "[unit] files: oversize and disallowed types are skipped with files_skipped" do
    calls = []
    big = AgentMessages::Attachments::MAX_BYTES.fetch("office") + 1
    bytes = { "big.xlsx" => xlsx_bytes.ljust(big, "\0".b), "macro.xlsx" => ooxml_bytes("[Content_Types].xml", "xl/workbook.xml", "xl/vbaProject.bin"),
              "plain.xlsx" => ooxml_bytes("readme.txt"), "holds.docx" => ooxml_bytes("inner/[Content_Types].xml", "inner/word/document.xml"),
              "page.pdf" => "<html>sign in</html>".b, "empty.doc" => "".b }
    files = [ teams_file("run.exe", id: "E1"), teams_file("deck.pptx", id: "E2"), teams_file("noext", id: "E3", fileType: "") ] +
            bytes.keys.each_with_index.map { |name, n| teams_file(name, id: "B#{n}", url: "https://#{DOWNLOAD_HOST}/dl/#{name}?tempauth=t") }
    row = with_files(calls) { |uri, io| io.write(bytes.fetch(File.basename(uri.path))) }.call(teams_file_activity(*files, text: "these"))

    assert_not row.attachments.attached?
    reasons = skipped(row).to_h { |f| [ f["filename"], f["reason"] ] }
    assert_equal (%w[run.exe deck.pptx noext] + bytes.keys).sort, reasons.keys.sort
    assert_equal bytes.size, calls.size, "a type the name rules out is never fetched"
    %w[run.exe deck.pptx noext macro.xlsx plain.xlsx holds.docx page.pdf].each { |name| assert_match(/is not an image, a PDF or an Office file/, reasons[name], name) }
    assert_match(/over 20 MB/, reasons["big.xlsx"])
    assert_match(/empty/, reasons["empty.doc"])
  end

  test "[unit] files: the eleventh file is skipped unfetched, and a failed store never loses the message" do
    calls = []
    files = (1..11).map { |n| teams_file("f#{n}.xlsx", id: "N#{n}") }
    row = with_files(calls).call(teams_file_activity(*files, id: "880"))
    assert_equal [ 10, 10, [ "f11.xlsx" ] ], [ row.attachments.count, calls.size, skipped(row).map { |f| f["filename"] } ]

    boom = with_files { |*_args| raise "boom" }.call(teams_file_activity(teams_file(id: "X1"), id: "881"))
    assert_equal [ "received", [ { "filename" => "form.xlsx", "reason" => "could not be stored" } ] ], [ boom.status, skipped(boom) ]
  end

  test "[unit] files: channel and group chat files are skipped with a recorded reason and never fetched" do
    calls = []
    reference = { "contentType" => "reference", "contentUrl" => "https://contoso.sharepoint.com/sites/x/form.xlsx", "name" => "form.xlsx" }
    channel = with_files(calls).call(teams_activity(text: "Avi, fill this", id: "901", attachments: [ reference ]))
    group = with_files(calls).call(teams_activity(text: "Avi, and this", id: "902", channel: "19:group@unq.gbl.spaces",
                                                  conversation_type: "groupChat", attachments: [ teams_file("g.xlsx") ]))

    assert_empty calls
    [ [ channel, "form.xlsx" ], [ group, "g.xlsx" ] ].each do |row, name|
      assert_not row.attachments.attached?
      assert_equal [ { "filename" => name, "reason" => AgentMessages::TeamsFiles::NOT_PERSONAL } ], skipped(row)
    end
  end

  test "[unit] files: a pasted picture is recorded as not read; the text/html copy of a message is not a file" do
    calls = []
    image = { "contentType" => "image/*", "contentUrl" => "#{SERVICE_URL}v3/attachments/0-x/views/original" }
    row = with_files(calls).call(teams_file_activity(image, text: "see this"))
    plain = with_files(calls).call(teams_file_activity(text: "just words", id: "910"))

    assert_empty calls
    assert_equal [ { "filename" => "file", "reason" => AgentMessages::TeamsFiles::INLINE_IMAGE } ], skipped(row)
    assert_nil skipped(plain)
    assert_nil with_files(calls).call(teams_file_activity(text: " ", id: "911")), "no text and no file is still not stored"
  end

  test "[unit] files: the job keeps the activity, and so the download URL, out of the log" do
    assert_equal false, TeamsIngestJob.log_arguments
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    assert_equal "[FILTERED]", filter.filter(teams_file).dig("content", "downloadUrl")
  end

  test "[unit] files: a held sender's file is never fetched, and is recorded" do
    AgentMessages::Answerers.reset!
    AgentMessages::TeamsRoutes.current = teams_routes
    AgentPerson.seed_owner!
    calls = []
    row = with_files(calls).call(teams_file_activity(teams_file, text: "fill this"))

    assert_equal "held", row.status
    assert_empty calls
    assert_not row.attachments.attached?
    assert_equal [ { "filename" => "form.xlsx", "reason" => AgentMessages::TeamsFiles::HELD } ], skipped(row)
  ensure
    AgentMessages::TeamsRoutes.reset!
  end

  # The real fetch, Net::HTTP stubbed: `answers` maps a host to [response class, code, headers, body].
  def with_http(answers, seen)
    start = lambda do |host, _port, **_opts, &block|
      http = Object.new
      http.define_singleton_method(:request) do |request, &inner|
        seen << [ host, request.to_hash ]
        klass, code, headers, body = answers.fetch(host)
        response = klass.new("1.1", code, "")
        headers.each { |k, v| response[k] = v }
        response.define_singleton_method(:read_body) { |&chunks| chunks.call(body) }
        inner.call(response)
      end
      block.call(http)
    end
    Net::HTTP.stub(:start, start) { yield }
  end

  def real_ingest = AgentMessages::TeamsIngest.new(routes: teams_routes, answerers: AgentMessages::Answerers.current)

  test "[unit] files: the download sends no Authorization header, and follows a redirect only to a SharePoint host" do
    seen = []
    answers = { DOWNLOAD_HOST => [ Net::HTTPFound, "302", { "location" => "https://contoso.sharepoint.com/blob/1" }, "" ],
                "contoso.sharepoint.com" => [ Net::HTTPOK, "200", {}, xlsx_bytes ] }
    row = with_http(answers, seen) { real_ingest.call(teams_file_activity(teams_file, id: "920")) }

    assert row.attachments.attached?, skipped(row).inspect
    assert_equal [ DOWNLOAD_HOST, "contoso.sharepoint.com" ], seen.map(&:first)
    assert(seen.none? { |_host, headers| headers.key?("authorization") })

    seen.clear
    away = { DOWNLOAD_HOST => [ Net::HTTPFound, "302", { "location" => "https://storage.example/blob/1" }, "" ] }
    row = with_http(away, seen) { real_ingest.call(teams_file_activity(teams_file(id: "R2"), id: "921")) }
    assert_equal [ DOWNLOAD_HOST ], seen.map(&:first), "the redirect is not followed"
    assert_equal [ { "filename" => "form.xlsx", "reason" => AgentMessages::TeamsFiles::OFF_LIST } ], skipped(row)

    loop_back = { DOWNLOAD_HOST => [ Net::HTTPFound, "302", { "location" => "https://#{DOWNLOAD_HOST}/again?tempauth=t" }, "" ] }
    seen.clear
    row = with_http(loop_back, seen) { real_ingest.call(teams_file_activity(teams_file(id: "R3"), id: "922")) }
    assert_equal AgentMessages::TeamsFiles::MAX_REDIRECTS + 1, seen.size
    assert_not row.attachments.attached?
  end

  test "[unit] files: a refused or failed download is recorded, and a body past the size cap stops the read" do
    refused = with_http({ DOWNLOAD_HOST => [ Net::HTTPUnauthorized, "401", {}, "" ] }, []) { real_ingest.call(teams_file_activity(teams_file(id: "D1"), id: "930")) }
    assert_equal AgentMessages::TeamsFiles::NO_ACCESS, skipped(refused).first["reason"]

    failed = with_http({ DOWNLOAD_HOST => [ Net::HTTPNotFound, "404", {}, "" ] }, []) { real_ingest.call(teams_file_activity(teams_file(id: "D2"), id: "931")) }
    assert_equal "could not be downloaded", skipped(failed).first["reason"]

    huge = "\0".b * (AgentMessages::TeamsFiles::MAX_BYTES + 1)
    over = with_http({ DOWNLOAD_HOST => [ Net::HTTPOK, "200", {}, huge ] }, []) { real_ingest.call(teams_file_activity(teams_file(id: "D3"), id: "932")) }
    assert_equal "it is over the size limit", skipped(over).first["reason"]
  end

  # ---- hardening from the file intake's review (epic cw-forms-chat, piece 7) ----

  test "[unit] files: the download host is ONE label under sharepoint.com" do
    calls = []
    %w[contoso.sharepoint.com contoso-my.sharepoint.com].each_with_index do |host, i|
      row = with_files(calls).call(teams_file_activity(teams_file(id: "H#{i}", url: "https://#{host}/x.xlsx?tempauth=t"), id: "94#{i}"))
      assert row.attachments.attached?, "#{host}: #{skipped(row).inspect}"
    end
    assert_equal 2, calls.size

    [ "a.b.sharepoint.com", "contoso.sharepoint.com.", "-bad.sharepoint.com", "bad-.sharepoint.com",
      "con_toso.sharepoint.com", "#{'a' * 64}.sharepoint.com", "contoso.sharepoint.com.evil.example" ].each_with_index do |host, i|
      row = with_files(calls).call(teams_file_activity(teams_file(id: "N#{i}", url: "https://#{host}/x.xlsx?tempauth=t"), id: "95#{i}"))
      assert_equal [ { "filename" => "form.xlsx", "reason" => AgentMessages::TeamsFiles::BAD_LINK } ], skipped(row), host
    end
    assert_equal 2, calls.size, "nothing was fetched from a refused host"
  end

  test "[unit] files: the whole download has one deadline, across chunks and redirects" do
    now = 0.0
    files = AgentMessages::TeamsFiles.new(clock: -> { now })
    slow = AgentMessages::TeamsIngest.new(routes: teams_routes, answerers: AgentMessages::Answerers.current, files: files)
    opts_seen = []
    start = lambda do |host, _port, **opts, &block|
      opts_seen << opts.slice(:open_timeout, :read_timeout)
      http = Object.new
      http.define_singleton_method(:request) do |_request, &inner|
        response = if host == DOWNLOAD_HOST
                     Net::HTTPFound.new("1.1", "302", "").tap { |r| r["location"] = "https://contoso.sharepoint.com/blob/1" }
                   else
                     Net::HTTPOK.new("1.1", "200", "").tap do |r|
                       r.define_singleton_method(:read_body) do |&chunks|
                         3.times do
                           now += 9 # each chunk well inside the 30-second read timeout
                           chunks.call("x")
                         end
                       end
                     end
                   end
        now += 70 if host == DOWNLOAD_HOST
        inner.call(response)
      end
      block.call(http)
    end

    row = Net::HTTP.stub(:start, start) { slow.call(teams_file_activity(teams_file(id: "T1"), id: "960")) }

    assert_equal [ { "filename" => "form.xlsx", "reason" => AgentMessages::TeamsFiles::TOO_SLOW } ], skipped(row)
    assert_not row.attachments.attached?
    assert_equal 5, opts_seen.first[:open_timeout]
    assert_equal 30, opts_seen.first[:read_timeout]
    assert_equal AgentMessages::TeamsFiles::TOTAL_TIMEOUT - 70, opts_seen.last[:read_timeout].round, "the redirect gets what is left, not a fresh budget"
  end

  test "[unit] files: a sealed activity holds no download link, and the ingest opens the seal to fetch" do
    activity = teams_file_activity(teams_file("vendor form.xlsx"), id: "970")
    sealed = AgentMessages::TeamsFiles.seal(activity)

    assert_not_includes sealed.to_json, "tempauth"
    assert_not_includes sealed.to_json, "download.aspx"
    assert_includes activity.to_json, "tempauth", "the caller's own activity is not changed"
    content = sealed["attachments"].last["content"]
    assert_nil content["downloadUrl"]
    assert_equal activity["attachments"].last.dig("content", "downloadUrl"), AgentMessages::TeamsFiles.unseal(content["downloadUrlSealed"])

    urls = []
    files = AgentMessages::TeamsFiles.new(fetcher: lambda { |uri, io|
      urls << uri.to_s
      io.write(xlsx_bytes)
    })
    row = AgentMessages::TeamsIngest.new(routes: teams_routes, answerers: AgentMessages::Answerers.current, files: files).call(sealed)
    assert row.attachments.attached?, skipped(row).inspect
    assert_equal [ activity["attachments"].last.dig("content", "downloadUrl") ], urls

    assert_nil AgentMessages::TeamsFiles.unseal("not-a-seal")
    travel(AgentMessages::TeamsFiles::SEAL_TTL + 1.minute) do
      assert_nil AgentMessages::TeamsFiles.unseal(content["downloadUrlSealed"]), "a seal expires"
    end
    tampered = sealed.deep_dup.tap { |a| a["attachments"].last["content"]["downloadUrlSealed"] = "x" }
    row = AgentMessages::TeamsIngest.new(routes: teams_routes, answerers: AgentMessages::Answerers.current, files: files)
                                    .call(tampered.merge("id" => "971"))
    assert_equal AgentMessages::TeamsFiles::BAD_LINK, skipped(row).first["reason"]
  end
end
