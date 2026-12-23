require "test_helper"

# finalize's two proofs beyond "live" (rel-20261222-4011e2): a repo with no
# prod_deploy (turf-vault) is confirmed when origin/main carries the frozen SHA, and
# a Heroku app is DEPLOYED-DARK only when its newest Deploy is the frozen SHA and the
# router answers H82 (Eco dyno hours exhausted). Every other non-200 still refuses.
class Release::FinalizeDarkAppsTest < ActiveSupport::TestCase
  S = Release::ShipSequence

  # The router's answer to GET https://greigmcritchie.com/up, 2026-12-22, trimmed to
  # the part the decision reads (the style block cut).
  H82_BODY = <<~HTML.freeze
    <!DOCTYPE html>
    <html>
      <head>
        <meta charset="utf-8">
        <title>Application&#39;s dyno hours exhausted Error</title>
      </head>
      <body>
        <iframe src="https://www.herokucdn.com/error-pages/application-error.html"></iframe>
      </body>
    </html>
  HTML
  H10_BODY = H82_BODY.sub("Application&#39;s dyno hours exhausted Error", "Application Error").freeze

  def confirm(**over)
    S.deploy_confirmation(**{ strategy: "git_push_heroku", up_ok: false, deployed_at_sha: true,
                              h82: true, allow_dark: true }.merge(over))
  end

  # --- a repo with no prod_deploy ---------------------------------------------

  test "[unit] no prod_deploy: origin/main at or past the frozen SHA confirms it main-only" do
    assert_equal :main_only, S.deploy_confirmation(strategy: "", up_ok: false, main_carries: true)
    assert S.no_deploy_target_confirmed?(strategy: nil, main_carries: true)
  end

  test "[unit] no prod_deploy: origin/main behind the frozen SHA, or unreadable, refuses" do
    assert_nil S.deploy_confirmation(strategy: "", up_ok: false, main_carries: false)
    assert_nil S.deploy_confirmation(strategy: "", up_ok: false, main_carries: nil)
  end

  test "[unit] a repo WITH a strategy never takes the main-only path" do
    assert_nil S.deploy_confirmation(strategy: "git_push_heroku", up_ok: false, main_carries: true)
    assert_nil S.deploy_confirmation(strategy: "github_actions", up_ok: false, main_at_sha: true, main_carries: true)
  end

  test "[unit] the main-only gap names the one missing condition, not a smoke_url" do
    reason = S.confirmation_gap_reason(strategy: "", up_ok: false, main_carries: false, smoke_url: "")

    assert_includes reason, "no prod_deploy declared"
    assert_includes reason, "does not carry the frozen SHA"
    refute_includes reason, "smoke_url"
  end

  # --- the H82 page -------------------------------------------------------------

  test "[unit] the router's 503 dyno-hours page reads as H82" do
    assert S.heroku_h82_response?(code: "503", body: H82_BODY)
  end

  test "[unit] a non-H82 503 (H10's Application Error page) is not H82" do
    assert_not S.heroku_h82_response?(code: "503", body: H10_BODY)
  end

  test "[unit] the H82 title on any status but 503 is not H82" do
    assert_not S.heroku_h82_response?(code: "500", body: H82_BODY)
    assert_not S.heroku_h82_response?(code: "", body: "")
  end

  # --- deployed-dark ------------------------------------------------------------

  test "[unit] H82 with the frozen SHA as the newest Deploy is deployed-dark" do
    assert_equal :dark, confirm
    assert_equal :dark, confirm(strategy: "repo_script")
  end

  test "[unit] H82 with a different deploy on top refuses" do
    assert_nil confirm(deployed_at_sha: false)
  end

  test "[unit] a non-H82 503 refuses even with the deploy at the SHA" do
    assert_nil confirm(h82: false)
  end

  test "[unit] dark is never confirmed unless the caller allows it (the cycle's prod verify)" do
    assert_nil confirm(allow_dark: false)
  end

  test "[unit] a Heroku app at the SHA with /up 200 is plain live, not dark" do
    assert_equal :live, confirm(up_ok: true, h82: false)
  end

  test "[unit] only Heroku strategies can be dark" do
    assert_nil confirm(strategy: "static_cloudflare")
    assert_nil confirm(strategy: "github_actions")
  end

  test "[unit] a 500 at the SHA refuses, and the gap says it is not dark" do
    assert_nil confirm(h82: false)
    reason = S.confirmation_gap_reason(strategy: "git_push_heroku", up_ok: false, deployed_at_sha: true,
                                       up_code: "500", heroku_app: "dads-app", smoke_url: "https://greigmcritchie.com")

    assert_includes reason, "answered 500"
    assert_includes reason, "not dark"
  end

  test "[unit] a down app whose deploy is not the SHA keeps the existing first gap" do
    reason = S.confirmation_gap_reason(strategy: "git_push_heroku", up_ok: false, deployed_at_sha: false,
                                       heroku_app: "dads-app", smoke_url: "https://greigmcritchie.com")

    assert_equal "prod /up did not answer 200", reason
  end

  # --- the seal's line ----------------------------------------------------------

  test "[unit] the seal note names each dark app and says it was not smoked" do
    note = S.dark_apps_seal_note("dads-app" => { "sha" => "c2fc0285aa11", "reason" => "eco_quota_h82" })

    assert_includes note, "dads-app @ c2fc028"
    assert_includes note, "not smoked"
    assert_nil S.dark_apps_seal_note({})
  end
end
