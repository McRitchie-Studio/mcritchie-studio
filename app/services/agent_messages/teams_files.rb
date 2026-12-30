require "net/http"
require "tempfile"

module AgentMessages
  # Fetches the files a person uploads to the bot in a Teams PERSONAL chat and
  # stores them where every chat file lives (AgentMessages::Attachments: the
  # private bucket, the type read from the bytes), as SlackFiles does for Slack.
  # The dispatcher reads them from the context bundle. Images, PDFs, and for
  # this path alone .xls, .xlsx, .doc and .docx (Attachments::CHAT_FILE_TYPES).
  #
  # WHAT TEAMS SENDS (learn.microsoft.com, bots-filesv4, read 2026-12-30): an
  # attachment whose contentType is CONTENT_TYPE and whose `content` carries a
  # short-lived `downloadUrl` on the tenant's SharePoint host, a `uniqueId`, a
  # `fileType` and sometimes a `tenantId`. A bot gets this in a personal chat
  # only. In a channel or group chat nothing here is fetched; a file named
  # there is recorded as skipped.
  #
  # NO TOKEN, EVER. Until 2027-03-01 the URL carries a `tempauth` query
  # parameter and is pre-authorised: a plain GET. This class sends no
  # Authorization header at all, so the Bot Connector token (Media::Teams)
  # cannot reach a download URL. A URL with no `tempauth` is not fetched: from
  # 2027-03-01 Microsoft wants a separate app-only FILE token for the URL's
  # host, got with a certificate (a client secret is refused), and the bot has
  # none yet. That file is skipped with NEEDS_TOKEN and reported.
  #
  # ONLY MICROSOFT'S HOSTS. https, port 443, a host under HOST_SUFFIXES. The
  # URL comes from the activity, so anything else is refused. Storage may answer
  # with a redirect to the host that holds the bytes: at most MAX_REDIRECTS are
  # followed, each to an allowed https host, and one that points anywhere else
  # is refused and reported. The URL is never logged.
  #
  # ONCE. A file's key is built from the tenant, the chat, the activity and the
  # file's ids, so a retried delivery reuses the stored blob.
  #
  # NEVER FATAL. A file that cannot be stored is SKIPPED with a reason a person
  # can read (envelope.files_skipped). The message is stored either way.
  class TeamsFiles
    CONTENT_TYPE = "application/vnd.microsoft.teams.file.download.info".freeze
    # A file Teams names but does not hand a bot: a channel's or group chat's.
    REFERENCE_TYPE = "reference".freeze
    # SharePoint and OneDrive in the commercial cloud. Microsoft's page: "Files
    # in OneDrive use a SharePoint host, such as contoso-my.sharepoint.com". Its
    # Teams SDK lists .sharepoint.us, .sharepoint-mil.us and .sharepoint.cn too;
    # those clouds do not deliver files to a bot, so they are left out.
    HOST_SUFFIXES = %w[.sharepoint.com].freeze
    PRE_AUTHORIZED_PARAM = "tempauth".freeze
    MAX_REDIRECTS = 3
    OPEN_TIMEOUT = 5
    READ_TIMEOUT = 30
    TYPES = Attachments::CHAT_FILE_TYPES
    MAX_BYTES = TYPES.values.uniq.map { |kind| Attachments::MAX_BYTES.fetch(kind) }.max
    # What a file may be called, checked before a fetch; the bytes decide after.
    EXTENSIONS = %w[png jpg jpeg webp gif heic heif pdf xls xlsx doc docx].freeze

    NOT_PERSONAL = "Teams gives a bot files only in a personal chat".freeze
    INLINE_IMAGE = "a pasted picture is not read yet; attach it as a file".freeze
    BAD_LINK = "it has a link the app will not follow".freeze
    NEEDS_TOKEN = "Microsoft now wants a file token the bot does not hold".freeze
    NO_ACCESS = "Microsoft would not hand it over; the link may have expired".freeze
    OFF_LIST = "Microsoft sent the download to a host the app does not fetch from".freeze
    HELD = "not fetched: the sender is not answered here, and the link expires".freeze

    class Unreadable < StandardError; end
    # A fault on our side or Microsoft's that triage should see.
    class NoAccess < Unreadable; end

    Result = Struct.new(:blobs, :skipped, keyword_init: true)

    # The attachments of `activity` that are a person's files: an uploaded file,
    # a file Teams only names, a pasted picture. Never the text/html copy of the
    # message, a card, or a link preview.
    def self.files(activity)
      Array(activity.to_h["attachments"]).select do |attachment|
        next false unless attachment.is_a?(Hash)

        type = attachment["contentType"].to_s.downcase
        type == CONTENT_TYPE || type == REFERENCE_TYPE || type.start_with?("image/")
      end
    end

    # `fetcher.call(uri, io)` writes the file at `uri` into `io`. It takes no
    # token: there is none to give.
    def initialize(fetcher: nil, logger: Rails.logger)
      @fetcher = fetcher || method(:http_get)
      @logger = logger
    end

    # `event` is TeamsIngest's normalized event: "files" (.files above),
    # "channel", "ts", "tenant_id", "conversation_type".
    def call(event)
      files = Array(event["files"]).select { |file| file.is_a?(Hash) }
      blobs = []
      skipped = files.drop(Attachments::MAX_FILES).map { |file| skip(file, "over the limit of #{Attachments::MAX_FILES} files") }
      files.first(Attachments::MAX_FILES).each_with_index do |file, index|
        blobs << store(file, event, index)
      rescue NoAccess => e
        report(e, event)
        skipped << skip(file, e.message)
      rescue Unreadable, Attachments::Refused => e
        skipped << skip(file, e.message)
      rescue StandardError => e
        report(e, event)
        skipped << skip(file, "could not be stored")
      end
      Result.new(blobs: blobs.uniq, skipped: skipped)
    end

    # Every file of the event, skipped unfetched for one reason.
    def unfetched(event, reason)
      Result.new(blobs: [], skipped: Array(event["files"]).select { |file| file.is_a?(Hash) }.map { |file| skip(file, reason) })
    end

    private

    def store(file, event, index)
      raise Unreadable, NOT_PERSONAL unless event["conversation_type"] == "personal"
      raise Unreadable, INLINE_IMAGE if file["contentType"].to_s.downcase.start_with?("image/")
      raise Unreadable, NOT_PERSONAL unless file["contentType"].to_s.casecmp?(CONTENT_TYPE)
      raise Unreadable, "file storage is not switched on" unless Attachments.enabled?

      name = name_of(file)
      raise Attachments::Refused.new(Attachments.type_refusal(name, TYPES), code: "ATTACHMENT_TYPE") unless EXTENSIONS.include?(extension(file, name))

      key = key_for(file, event, index, name)
      ActiveStorage::Blob.find_by(key: key) || fetched(file) do |io|
        Attachments.store!(io: io, filename: name, key: key, types: TYPES,
                           origin: { "teams" => { "tenant" => event["tenant_id"].to_s, "conversation" => event["channel"].to_s,
                                                  "activity" => event["ts"].to_s, "file" => content(file)["uniqueId"].to_s } })
      end
    end

    def fetched(file)
      uri = download_uri(file)
      Tempfile.create("teams-file", binmode: true) do |io|
        @fetcher.call(uri, io)
        io.rewind
        yield io
      end
    end

    # The file's download URL, only when it may be fetched with no token.
    def download_uri(file)
      uri = parse(content(file)["downloadUrl"])
      raise Unreadable, BAD_LINK unless allowed?(uri)
      raise NoAccess, NEEDS_TOKEN unless pre_authorized?(uri)

      uri
    end

    def parse(url)
      URI.parse(url.to_s)
    rescue URI::InvalidURIError
      nil
    end

    # https on port 443, no user info, a host under one of Microsoft's suffixes.
    def allowed?(uri)
      return false unless uri.is_a?(URI::HTTPS) && uri.port == 443 && uri.userinfo.nil?

      host = uri.host.to_s.downcase.chomp(".")
      HOST_SUFFIXES.any? { |suffix| host.end_with?(suffix) && host.length > suffix.length }
    end

    def pre_authorized?(uri)
      uri.query.to_s.split("&").any? { |pair| pair.split("=", 2).first.to_s.casecmp?(PRE_AUTHORIZED_PARAM) }
    end

    def content(file) = file["content"].is_a?(Hash) ? file["content"] : {}

    # The extension Teams gives (content.fileType), else the name's.
    def extension(file, name)
      (content(file)["fileType"].presence || File.extname(name).delete_prefix(".")).to_s.downcase
    end

    def key_for(file, event, index, name)
      ids = [ event["tenant_id"], event["channel"], event["ts"], content(file)["uniqueId"].presence || index ]
      "teams/#{ids.map { |id| id.to_s.gsub(/[^A-Za-z0-9.]/, '_') }.join('/')}/#{Attachments.safe_name(name)}"
    end

    def name_of(file) = (file["name"].presence || "file").to_s[0, 200]

    # The activity is named; a download URL never is.
    def report(error, event)
      @logger.warn("[agent-messages] Teams file on activity #{event['ts'].to_s[0, 40]} not stored: #{error.class}: #{error.message}")
      ErrorLog.capture!(error)&.update(target_name: "Teams file on #{event['ts'].to_s[0, 40]}")
    rescue StandardError
      nil
    end

    def skip(file, reason) = { "filename" => name_of(file), "reason" => reason.to_s[0, 200] }

    # Streams the file into `io` with NO Authorization header, stopping past the
    # largest size a file may be. A redirect is followed only to an allowed host.
    def http_get(uri, io, hops = MAX_REDIRECTS)
      location = nil
      Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) do |http|
        http.request(Net::HTTP::Get.new(uri)) do |response|
          case response
          when Net::HTTPSuccess
            response.read_body do |chunk|
              io.write(chunk)
              raise Unreadable, "it is over the size limit" if io.size > MAX_BYTES
            end
          when Net::HTTPRedirection then location = response["location"].to_s
          when Net::HTTPUnauthorized, Net::HTTPForbidden then raise NoAccess, NO_ACCESS
          else raise Unreadable, "could not be downloaded"
          end
        end
      end
      return if location.nil?

      target = redirect_target(uri, location)
      raise NoAccess, OFF_LIST unless hops.positive? && allowed?(target)

      http_get(target, io, hops - 1)
    rescue *Media::Http::NEVER_SENT, *Media::Http::MAYBE_SENT
      raise Unreadable, "could not be downloaded"
    end

    def redirect_target(uri, location)
      URI.join(uri, location)
    rescue URI::Error
      nil
    end
  end
end
