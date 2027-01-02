# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn,
  # /contacts searches by part of an email in `q`. Anchored: a bare :q would
  # partial-match every key containing a "q" (request, query, sequence).
  /\Aq\z/,
  # The public /contact form: a visitor's mobile number and message stay out of
  # the request log. Matched on the nested key (a regexp containing "\." is
  # tested against the full dotted path), because a bare :message would also
  # mask every other `message` param and, through filter_attributes, every
  # model's `message` column in an inspect. ContactSubmission filters its own.
  /\Acontact_submission\.(phone|message)\z/,
  # An app's error alert (POST /api/v1/error_alerts): its message, backtrace and
  # context stay out of the request log under the JSON wrapper key. The engine
  # already scrubs addresses and tokens from them before they leave the app, and
  # the signature rides in a header, which is never a param.
  /\Aerror_alert\.(message|backtrace|context|mail_transport)\z/,
  # A fact's value, nested (`fact.value`) and at the top level of a facts API
  # request. Scoped to that controller: a bare :value would mask every `value`
  # param. Fact filters its own column. The lambda below can only rewrite a
  # String, so Api::V1::FactsController#mask_logged_parameters masks a number or
  # a boolean, and every other parameter that is not a name.
  /\Afact\.value\z/,
  # A client bundle's file bodies (POST /api/v1/client_bundles/:sub): megabytes of
  # base64 that the request log has no use for.
  :content_base64,
  # The QuickBooks callback's realmId: Intuit's id for the company connected. Not a
  # secret, but it names a client's books. Filtered by key, not by controller: the
  # "Started GET" line's URL is filtered one query key at a time with no params to
  # scope by, so a controller-scoped lambda would leave it in that line. Anchored,
  # because no other param shares the name.
  /\ArealmId\z/,
  # A Teams upload's pre-authorised link (AgentMessages::TeamsFiles), wherever it nests.
  /(\A|\.)downloadUrl\z/i,
  # An admin login's one-time code, nested and at the top level of its own API.
  /\Aagent_login_request\.code\z/,
  lambda do |key, value, params = nil|
    next unless key.to_s == "code" && value.is_a?(String)

    value.replace("[FILTERED]") if params.is_a?(Hash) && params["controller"].to_s == "api/v1/agent_login_requests"
  end,
  # The TikTok, Google, Fathom, Egnyte and QuickBooks sign-ins' single-use auth code, on their callbacks only.
  lambda do |key, value, params = nil|
    next unless key.to_s == "code" && value.is_a?(String)

    value.replace("[FILTERED]") if params.is_a?(Hash) && %w[admin/tiktok admin/google admin/fathom admin/egnyte admin/quickbooks].include?(params["controller"].to_s)
  end,
  # The Microsoft 365 admin-consent callback's tenant id (MsgraphConnection
  # stores it encrypted). Filtered by key, not by controller: the "Started GET"
  # line's URL is filtered one query pair at a time, as a one-key hash with no
  # controller to scope by (see realmId above). Exact key, String values only:
  # the Teams ingest's `tenant` is a nested Hash, and the String check spares it.
  lambda do |key, value, _params = nil|
    value.replace("[FILTERED]") if key.to_s == "tenant" && value.is_a?(String)
  end,
  # A work item's pointer and revision in the "Started" line's URL, which is filtered
  # as a one-key hash (see `tenant`). Api::WorkItemRefusals masks them in the body.
  # One key only, so no other params and no model's inspect lose the names.
  lambda do |key, value, params = nil|
    value.replace("[FILTERED]") if %w[pointer revision].include?(key.to_s) && value.is_a?(String) && params.is_a?(Hash) && params.size == 1
  end,
  # The satellite visitor's IP the agent chat API takes for its per-IP cap
  # (Api::V1::AgentChatsController): hashed there, never stored, and kept out of
  # the request log here. Scoped to that controller: a bare :ip would partial-match
  # "zip", "recipient" and "description".
  lambda do |key, value, params = nil|
    next unless key.to_s == "ip" && value.is_a?(String)

    value.replace("[FILTERED]") if params.is_a?(Hash) && params["controller"].to_s == "api/v1/agent_chats"
  end,
  lambda do |key, value, params = nil|
    next unless key.to_s == "value" && value.is_a?(String)

    value.replace("[FILTERED]") if params.is_a?(Hash) && params["controller"].to_s == "api/v1/facts"
  end
]

# A redirect to a SIGNED storage URL logs as "Redirected to [FILTERED]": the URL
# carries the object key and a live signature (CtoChatAttachmentsController#show
# sends a chat file's 5-minute R2 link), and a log line outlives both the link
# and the reader's right to it. Strings match anywhere in the location.
Rails.application.config.filter_redirect += [
  "r2.cloudflarestorage.com", "X-Amz-Signature", "/rails/active_storage/disk/"
]
