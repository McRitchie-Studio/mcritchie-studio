require "test_helper"

# [unit] hub-report-only-csp: the hub sends its Content-Security-Policy as
# Content-Security-Policy-Report-Only on every HTML page, with a fresh nonce per
# request, and every inline <script> the hub's layout, its views and the engine's
# head render carries that nonce (config/initializers/content_security_policy.rb).
class ContentSecurityPolicyTest < ActionDispatch::IntegrationTest
  REPORT_ONLY = "Content-Security-Policy-Report-Only".freeze
  # Script types a browser executes, so CSP governs them. Data blocks
  # (application/json, application/ld+json, text/template) are not scripts.
  EXECUTABLE_TYPES = [ nil, "", "text/javascript", "application/javascript", "module", "importmap" ].freeze

  # Inline scripts the ENGINE renders with no nonce, each allowed by its pinned hash
  # until the engine nonces it. Lapses on its own: once the locked engine's file
  # renders a nonce, the lapse test below fails and asks for the entry's removal.
  ENGINE_PENDING_NONCE = {
    "studio/_at_time_script" => "app/views/studio/_at_time_script.html.erb"
  }.freeze

  def expected_policy(nonce)
    hashes = HubCsp::PINNED_SCRIPT_HASHES.values.map { |hash| "'#{hash}'" }.join(" ")
    [
      "default-src 'self'",
      "script-src 'self' 'unsafe-eval' 'report-sample' https://apis.google.com https://cdn.jsdelivr.net/npm/@huggingface/transformers@3.7.6/ #{hashes} 'nonce-#{nonce}'",
      "style-src 'self' 'unsafe-inline'",
      "img-src 'self' data: blob: https:",
      "media-src 'self' blob: https://assets.mcritchie.studio https://*.r2.cloudflarestorage.com",
      "font-src 'self' data:",
      "connect-src 'self' ws://www.example.com https://cdn.jsdelivr.net/npm/@huggingface/transformers@3.7.6/ https://huggingface.co https://*.hf.co http://localhost:* http://127.0.0.1:*",
      "frame-src 'self' https://calendar.google.com https://docs.google.com",
      "worker-src 'self' blob:",
      "object-src 'none'",
      "frame-ancestors 'self'",
      "base-uri 'self'",
      "form-action 'self' https://accounts.google.com",
      "report-uri /csp_reports"
    ].join("; ")
  end

  def header_nonce
    response.headers[REPORT_ONLY].to_s[/'nonce-([^']+)'/, 1]
  end

  def inline_scripts
    Nokogiri::HTML5(response.body).css("script").reject { |s| s["src"] }.select { |s| EXECUTABLE_TYPES.include?(s["type"]) }
  end

  def script_hash(script)
    "sha256-#{Base64.strict_encode64(Digest::SHA256.digest(script.text))}"
  end

  # Every inline script on the page either carries the header's nonce or is an
  # engine script still pending its nonce (allowed by hash).
  def assert_every_inline_script_nonced(page)
    nonce = header_nonce
    assert nonce.present?, "#{page}: no nonce in the header"
    pending_hashes = ENGINE_PENDING_NONCE.keys.map { |key| HubCsp::PINNED_SCRIPT_HASHES.fetch(key) }
    scripts = inline_scripts
    assert_operator scripts.size, :>=, 3, "#{page}: the scan found almost no inline scripts; is it reading the page?"
    unnonced = scripts.reject { |s| s["nonce"] == nonce || pending_hashes.include?(script_hash(s)) }
    assert_empty unnonced.map { |s| s.text.strip[0, 80] }, "#{page}: inline scripts without the request's nonce"
  end

  test "the landing page sends the exact report-only policy and no enforced one" do
    get root_path
    assert_response :success
    assert_nil response.headers["Content-Security-Policy"], "report-only phase: nothing may be enforced yet"
    assert_equal expected_policy(header_nonce), response.headers[REPORT_ONLY]
  end

  test "/build sends the exact policy and every inline script carries its nonce" do
    get build_path
    assert_response :success
    assert_equal expected_policy(header_nonce), response.headers[REPORT_ONLY]
    assert_every_inline_script_nonced("/build")
  end

  test "/tasks, signed in, sends the exact policy and every inline script carries its nonce" do
    log_in_as(users(:alex))
    get tasks_path
    assert_response :success
    assert_equal expected_policy(header_nonce), response.headers[REPORT_ONLY]
    assert_every_inline_script_nonced("/tasks")
  end

  # Chartkick renders one inline script per chart and nonces it by default (its
  # helper's `nonce` option defaults to true); this pins that it still does.
  test "/intelligence's chart scripts carry the nonce" do
    log_in_as(users(:alex))
    get intelligence_path
    assert_response :success
    assert inline_scripts.any? { |s| s.text.include?("Chartkick") }, "the page rendered no chart; the scan would prove nothing"
    assert_every_inline_script_nonced("/intelligence")
  end

  test "every inline script on the landing page carries the nonce, the meta tag included" do
    get root_path
    assert_every_inline_script_nonced("/")
    meta = Nokogiri::HTML5(response.body).at_css('meta[name="csp-nonce"]')
    assert_equal header_nonce, meta&.[]("content"), "csp_meta_tag must publish the same nonce"
  end

  # A Turbo visit keeps the document, and with it the policy and nonce of its full
  # load. A nonce reused across requests would let a script a later page brings in
  # run under the first page's policy (memory: turbo-nonce-carry-defeats-strict-csp).
  test "a Turbo visit gets a fresh nonce, never the previous page's" do
    log_in_as(users(:alex))
    get root_path
    first = header_nonce
    first_scripts = inline_scripts.filter_map { |s| s["nonce"] }

    get tasks_path, headers: { "Turbo-Visit" => "true", "Accept" => "text/html, application/xhtml+xml" }
    second = header_nonce
    assert first.present? && second.present?
    refute_equal first, second, "the nonce must be minted per request"
    refute_includes response.body, first, "the Turbo-visited page must not carry the previous page's nonce"
    assert_includes first_scripts, first
    assert inline_scripts.any? { |s| s["nonce"] == second }
  end

  test "every pinned hash is the hash of a script the layout renders" do
    get root_path
    rendered = inline_scripts.map { |s| script_hash(s) }
    stale = HubCsp::PINNED_SCRIPT_HASHES.reject { |_name, hash| rendered.include?(hash) }
    current = inline_scripts.reject { |s| s["src"] }.map { |s| "#{script_hash(s)}  #{s.text.strip[0, 60]}" }
    assert_empty stale, "Pinned script hashes match no rendered script; a layout script changed. " \
                        "Rendered hashes:\n#{current.join("\n")}"
  end

  test "an engine script pending its nonce lapses once the locked engine nonces it" do
    engine = Gem.loaded_specs.fetch("studio-engine").full_gem_path
    ENGINE_PENDING_NONCE.each do |name, file|
      source = File.read(File.join(engine, file))
      refute_match(/nonce/, source.lines.grep(/<script|tag\.script|javascript_tag/).join,
                   "#{file} now renders a nonce: drop #{name} from ENGINE_PENDING_NONCE (keep its hash for Turbo visits)")
    end
  end

  # [unit] hub-post-engine-cleanup: since studio-engine 0.136.0 the engine's
  # studio/_cropper_assets serves cropper.js and its CSS from this app's asset
  # pipeline, so the policy names no cdnjs file and no page loads one.
  # /profile/edit renders the avatar cropper, so it would still show one.
  test "the cropper loads from this app's own assets, and the policy names no cdnjs file" do
    directives = Rails.application.config.content_security_policy.directives
    refute(directives.values.flatten.any? { _1.to_s.include?("cdnjs") }, "a directive still names cdnjs")

    log_in_as(users(:alex))
    get edit_profile_path
    assert_response :success
    page = Nokogiri::HTML5(response.body)
    script = page.at_css('script[src*="studio/cropper-1.6.2"]')
    style = page.at_css('link[rel="stylesheet"][href*="studio/cropper-1.6.2"]')
    assert script && style, "control: /profile/edit rendered no cropper tags, so the cdnjs check below would prove nothing"
    refute_match(%r{\Ahttps?://}, script["src"], "the cropper script must come from this app")
    refute_match(%r{\Ahttps?://}, style["href"], "the cropper style must come from this app")
    refute_includes response.body, "cdnjs.cloudflare.com"
  end

  # [unit] drive-files-you-pick: the Google Picker's loader host may run scripts
  # and its frame host may be framed, and nothing wider: a host, never a wildcard.
  test "the policy admits the Google Picker's loader and frame hosts only" do
    directives = Rails.application.config.content_security_policy.directives
    assert_includes directives["script-src"], "https://apis.google.com"
    assert_includes directives["frame-src"], "https://docs.google.com"
    refute(directives["script-src"].any? { _1.to_s.include?("*") }, "no wildcard script host")
    refute_includes directives["script-src"], "https://docs.google.com"
  end

  # [unit] voice-profile-on-every-profile: the voice row's model downloads.
  # The runtime may run only from its own pinned package path, never the whole
  # CDN, and the model may be fetched from Hugging Face and nowhere it may run.
  test "the policy admits the voice model's runtime path and its download hosts only" do
    directives = Rails.application.config.content_security_policy.directives
    runtime = "https://cdn.jsdelivr.net/npm/@huggingface/transformers@3.7.6/"
    assert_includes directives["script-src"], runtime
    refute_includes directives["script-src"], "https://cdn.jsdelivr.net"
    refute_includes directives["script-src"], "https://huggingface.co"
    assert_includes directives["connect-src"], runtime
    assert_includes directives["connect-src"], "https://huggingface.co"
    assert_includes directives["connect-src"], "https://*.hf.co"
  end

  # [integration] voice-profile-on-every-profile: the voice row records from the
  # microphone, so no Permissions-Policy may deny it. Rails' generated template
  # ships `policy.microphone :none` commented out; uncommenting it would turn
  # every setup into a silent refusal.
  test "no permissions policy denies the microphone" do
    get root_path

    header = response.headers["Permissions-Policy"].to_s + response.headers["Feature-Policy"].to_s
    refute_match(/microphone=\(\)|microphone 'none'/, header)
    policy = Rails.application.config.permissions_policy
    refute_equal [ "'none'" ], policy&.directives&.fetch("microphone", nil), "the app-wide policy denies the microphone"
  end

  test "the policy is report-only with a per-request nonce on script-src only" do
    config = Rails.application.config
    assert config.content_security_policy_report_only
    assert_equal %w[script-src], config.content_security_policy_nonce_directives
    request = ActionDispatch::TestRequest.create
    nonces = Array.new(3) { config.content_security_policy_nonce_generator.call(request) }
    assert_equal 3, nonces.uniq.size
    # Read through the directives hash, never by calling the directive method (a setter).
    refute_includes config.content_security_policy.directives["script-src"], "'unsafe-inline'"
  end
end
