source "https://rubygems.org"

ruby "3.3.11"

# Bundle edge Rails instead: gem "rails", github: "rails/rails", branch: "main"
gem "rails", "~> 8.1"
# Pinned for its security floor: 2.21.2 carries the fix. The cap holds the major, so
# json 3 (which also moves rubocop) arrives in its own change, not with a lock refresh.
gem "json", "~> 2.21", ">= 2.21.2"
# The modern asset pipeline for Rails [https://github.com/rails/propshaft]
gem "propshaft", "~> 1.3"
# Use postgresql as the database for Active Record
gem "pg", "~> 1.1"
# Durable Active Job backend for production worker dynos.
gem "solid_queue", "~> 1.4"
# Websocket framing for the agent mailbox's Discord Gateway client
# (AgentMessages::DiscordGateway). Already in the bundle through Action Cable;
# named here because the app now calls it directly.
gem "websocket-driver", "~> 0.9", ">= 0.9.2"
# Database-backed cache store, used for Rack::Attack's throttle counters
# (config/initializers/rack_attack.rb) so they are shared by every dyno.
gem "solid_cache", "~> 1.0"
# Use the Puma web server [https://github.com/puma/puma]
# 7.2.3 carries the security fixes; the cap holds the major, which is its own change.
gem "puma", "~> 7.2", ">= 7.2.3"
# Use JavaScript with ESM import maps [https://github.com/rails/importmap-rails]
gem "importmap-rails"
# Hotwire's SPA-like page accelerator [https://turbo.hotwired.dev]
gem "turbo-rails"
# Hotwire's modest JavaScript framework [https://stimulus.hotwired.dev]
gem "stimulus-rails"
# Use Redis adapter to run Action Cable in production
# gem "redis", ">= 4.0.1"

# Use Kredis to get higher-level data types in Redis [https://github.com/rails/kredis]
# gem "kredis"

gem "omniauth"
gem "omniauth-google-oauth2"

# Google Workspace — Drive + Gmail, reached with a service account under
# domain-wide delegation. The official clients rather than hand-rolled
# Net::HTTP: DWD authorization is a signed JWT assertion exchanged for an
# access token, and googleauth already implements that signing (and the refresh
# around it) correctly. Hand-rolling it buys nothing and owns a crypto path
# forever. NOTE these are a DIFFERENT lane from omniauth-google-oauth2 above,
# which is the hub's SSO sign-in and shares no credential with them.
gem "google-apis-drive_v3", "~> 0.87"
gem "google-apis-gmail_v1", "~> 0.53"
gem "googleauth", "~> 1.17"
# Microsoft Teams: verifies the Bot Framework JWT on POST /webhooks/teams/messages
# (AgentMessages::TeamsAuth). Already locked as googleauth's and oauth2's dependency.
gem "jwt", "~> 3.1"

# Bookkeeping (Books::, task studio-books-month-close): pdf-reader pulls the text
# out of bank statement PDFs on a dyno, where there is no poppler; caxlsx writes
# the month-close workbook that Drive converts into a native Sheet.
gem "pdf-reader", "~> 2.15"
gem "caxlsx", "~> 4.2"
# Form-fill engine (lib/form_fill/package.rb) reads and rewrites .xlsx and .docx,
# which are zips. Already locked as caxlsx's dependency.
gem "rubyzip", ">= 2.4", "< 4"
gem "omniauth-rails_csrf_protection"

# Rate limiting (prelaunch audit H6 — SSO hub brute-force prevention)
gem "rack-attack"

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[ mswin mswin64 mingw x64_mingw jruby ]

# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", require: false

# Use Active Storage variants [https://guides.rubyonrails.org/active_storage_overview.html#transforming-images]
gem "image_processing", "~> 2.0", ">= 2.0.3"
# Declared DIRECTLY rather than left to image_processing to supply it. Active
# Storage hardens libvips against untrusted content by calling
# Vips.block_untrusted(true), but only when `require "ruby-vips"` succeeds
# (activestorage/lib/active_storage/vips.rb). If the gem ever leaves the bundle
# that require fails, VIPS_AVAILABLE flips to false, and the hardening silently
# never runs — the app still boots and still handles images through mini_magick,
# so nothing reports the loss. image_processing 2 declares no ruby-vips
# dependency, so this line is the only thing that keeps the gem in the bundle.
# 2.2.1 is the floor that has block_untrusted.
#
# `require: false` is LOAD-BEARING, not tidiness. ruby-vips binds the libvips C
# library at REQUIRE time, so letting Bundler.require it would abort boot with
# LoadError on any machine that lacks libvips — every developer Mac. Active
# Storage does its own require inside a rescue, which is the only require this
# gem needs. Guarded by test/lib/vips_dependency_test.rb.
gem "ruby-vips", ">= 2.2.1", "< 3", require: false
gem "aws-sdk-s3", require: false
# Streams the alt video asset zips (AltVideoDownloadsController): entries are
# written as they are read from R2, store-only, so a ~300 MB zip never sits in
# dyno memory and the first byte leaves inside Heroku's 30 s window. 6.3.6 is
# the floor: before it, a rolled-back entry (a file that failed part way) left
# the end record miscounting entries and the zip unreadable to strict readers.
# Guarded by test/lib/zip_kit_dependency_test.rb.
gem "zip_kit", "~> 6.3", ">= 6.3.6"

# Charts for the /intelligence task-development trends dashboard. Chartkick
# renders Chart.js (pinned via importmap, no build step); Groupdate powers the
# time-series (group_by_week) trend aggregations.
gem "chartkick"
gem "groupdate"

group :development, :test do
  # See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem
  gem "debug", platforms: %i[ mri mswin mswin64 mingw x64_mingw ], require: "debug/prelude"

  # Audits gems for known security advisories (bin/bundler-audit; config/bundler-audit.yml
  # holds the ignore list). CI's static lane runs it with a fresh advisory list.
  gem "bundler-audit", require: false

  # Static analysis for security vulnerabilities [https://brakemanscanner.org/]
  gem "brakeman", require: false

  # Omakase Ruby styling [https://github.com/rails/rubocop-rails-omakase/]
  gem "rubocop-rails-omakase", require: false
end

group :development do
  # Use console on exceptions pages [https://github.com/rails/web-console]
  gem "web-console"
end

group :test do
  # Use system testing [https://guides.rubyonrails.org/testing.html#system-testing]
  gem "capybara"
  gem "selenium-webdriver"
  # test/lib/lead_sweep_test.rb parses XML with it. Ruby 3.3 ships rexml as a bundled
  # gem, so it must be named here: selenium-webdriver 4.55 no longer brings it.
  gem "rexml"
  # minitest 6.0 dropped minitest/mock (Object#stub / Minitest::Mock); the suite
  # relies on Object#stub. Rails only needs >= 5.15, so pin to the 5.x line.
  gem "minitest", "~> 5.25"
end
gem "dotenv-rails", groups: [:development, :test]
gem "redcarpet"
gem "tailwindcss-rails", "~> 4.5"
# Sentry — production error monitoring. ErrorLog.capture! fans out to Sentry
# when SENTRY_DSN env var is set. No-op if absent.
gem "sentry-ruby"
gem "sentry-rails"

# 0.33.0 made the environment banner the navbar's SIBLING rather than its child:
# the layout renders studio/banners/stack immediately before the header. 0.39.0
# changed how the header clears those bars, and THAT is why this floor is 0.39
# and not 0.33. Through 0.38 the stack was sticky and measured itself with a
# ResizeObserver, publishing --studio-bars-h for the header to offset by; the
# header therefore painted at the server's guess and JUMPED when the measurement
# landed. 0.39.0 deleted the property and put the bars in normal flow, so they
# reserve their own space and the header pins at a plain, static top-0.
#
# The floor is LOAD-BEARING, not cosmetic. The render call this layout makes
# works on 0.33+, so a lower floor still resolves, still boots, and still looks
# correct at the top of the page — which is exactly what makes it dangerous.
# MEASURED here against 0.38.0 with this layout: the stack is sticky at z-60 and
# our static top-0 header is sticky at z-50, so the two collide ONLY ONCE
# SCROLLED. At scroll 0 they do not overlap at all; at scrollY 600 the bars
# covered 47px of the header's 53px — the navbar is underneath the bars, and a
# check run at the top of the page reports it healthy. Lower this floor and that
# comes back, invisibly to any scroll-0 or markup-level test.
#
# Bars brand off --color-warning / --color-danger, so they follow this app's theme.
#
# 0.40.0 RAISED THE FLOOR AGAIN, and this one is not a rendering nicety — it is a
# missing file. 0.40.0 is the first version to ship `studio/_at_time_script`, and
# the layout now renders it after deleting the hub's fork. On 0.39.x that render
# raises ActionView::MissingTemplate on EVERY page, so the failure is at least
# loud. The quieter half is the helper: Studio::AtTimeHelper also arrives in
# 0.40.0, and release_state_label calls at_time_tag.
#
# 0.42.0 raised it again, for the email side rather than the layout: this app's
# UserMailer calls Studio::Banner.for(name:) and EmailCatalog.subject_for, and
# /admin/emails is drawn from Studio::EmailSetting + Studio::EmailPreviewTarget.
#
# 0.43.0 WAS THE FLOOR until the pinned stack (below), and it fails the same way
# 0.40.0 did — the API is simply not there, so it is a NoMethodError rather than
# a cosmetic regression. user_mailer.rb:44-46 reads the operator's body copy and
# button straight off the catalog: EmailCatalog.body, .cta_text, .cta_color and
# .cta_enabled?. MEASURED against the installed 0.42.0 sources, none of those
# four methods exists, its Entry struct declares no :body / :cta_text /
# :cta_color / :cta_enabled / :supports_cta members, and its
# user_mailer/magic_link.html.erb never reads @body or @cta_text at all.
#
# The schema half moves with the same version: studio_email_settings gains body,
# cta_text, cta_color, cta_enabled and discord_url from 0.43's
# add_body_cta_footer_to_studio_email_settings migration. So a host resolved
# below 0.43 has neither the methods nor the columns behind them, and the
# operator's copy on /admin/emails has nowhere to be stored and nothing to read
# it.
#
# THE PIN DOES FLOOR — `~> 0.65` is `>= 0.65, < 1.0`, so a plain `bundle update`
# cannot walk this app backwards. What a pin string cannot do is speak for the
# version that RESOLVED: a pin loosened later, a `path:`/`git:` override, a
# hand-edited lockfile, or an unmigrated database all get past it.
# test/lib/engine_pin_contract_test.rb asserts the resolved version and columns.
#
# 0.65.0 WAS THE FLOOR: it shipped the pinned-stack publisher (any element
# carrying data-pin publishes --pin-<name>-h and --pin-<name>-bottom) and the task
# board positioned off it, replacing ~40 lines of Alpine that measured the header
# and chased it through its collapse (task stop-headers-chasing-navbar).
#
# 0.72.3 IS THE FLOOR NOW, and a HARD one for the same reason one rung up. That
# release rebuilt the publisher to COMPOSE the stack — --pin-stack-bottom (the
# bottom of the whole stack) and --pin-<name>-top (the bottom of everything above
# that layer) — and this app now positions off those and nothing else: the lane
# headers from --pin-stack-bottom, the app-ladder strip from --pin-apps-top. Below
# 0.72.3 NEITHER is published, both var() fall back to 0px, and the strip and
# every stage header pile up under the navbar.
#
# The composed pair replaced `max(--pin-nav-bottom, --pin-apps-bottom)` here, which
# was wrong twice over: it made this app re-enumerate the layers on every new piece
# of pinned chrome, and a max() over two custom properties is only meaningful if
# they were written in the SAME FRAME — which they were not, because the publisher
# deferred its write to requestAnimationFrame while the strip's visibility flipped
# synchronously. Measured on production, parked and untouched: the lane header top
# went 152 -> 53 -> 152 -> 53px in 240ms behind two Turbo broadcasts (task
# rebuild-pinned-stack-primitive / adopt-composed-pinned-stack).
#
# The old `~> 0.65` already RESOLVED past this, so the resolver never sees the
# bump; it is the FLOOR that moved, which is what this comment records.
#
# 0.77.4 for the R2 move (config/initializers/00_storage_backend.rb): 0.77 added
# Studio.s3_endpoint, and 0.77.4 keeps sign-in email banners working on R2.
#
# 0.82 for site identity and link previews (Studio::SiteIdentity, the
# /admin/link_preview page, Studio::LinkPreviewBots): task hub-adopts-link-preview.
#
# 0.83 for the site footer and booking primitives (Studio.site_footer,
# Studio.booking_url, studio_site_footer, studio_booking_frame): task
# hub-adopts-engine-footer. It also carries Leaflet, which this app used to vendor.
#
# 0.84 is the floor: it makes the booking crop per-site (Studio.booking_crop,
# set in config/initializers/studio.rb) and adds Studio.booking_path. On 0.83
# the crop was one fixed window that hid the last slots of this schedule's
# fullest day.
#
# 0.92 is the floor now: it adds Studio.lookbook_in_production, which
# config/initializers/studio.rb sets, and makes the component gallery opt-in by
# bundle (task hub-shows-lookbook-gallery-live). Below 0.92 that setter raises
# NoMethodError at boot.
#
# 0.95 is the floor now: it is the first engine with the URL guard that looks a
# host name up and hands back the addresses it vetted
# (Studio::ImageCache.vet_source_url!, .pinned_http and UnresolvedSourceHost),
# which Videos::AssetZip::Fetcher and Appearances::FetchableUrl call by
# name (task url-guard-remaining-fetchers). On 0.92 to 0.94 the asset zip's
# sheet fetch raises NoMethodError. The lock was already past it; only the
# floor moved (task recast-wrap-loose-ends).
#
# 0.136.0 is the floor now (task hub-post-engine-cleanup). It serves cropper.js
# and its CSS from the app's own assets (studio/_cropper_assets), so the hub's
# CSP names no cdnjs file, and its navbar draws the brand as the h1 only on a
# page with none of its own (studio_page_has_h1?), so the hub passes no
# brand_heading. Below 0.136.0 nothing raises: the cropper loads from cdnjs
# outside the policy, and every page with a page header has two h1s.
#
# 0.147 is the floor now (task engine-deprecation-ledger): the hub sets every
# Studio setting directly, with no respond_to? guard. 0.141.0 lacks several
# (Studio.loader_overlay, the voice settings); the 0.147.1 lock has them all.
gem "studio-engine", "~> 0.147"

# The component gallery (Lookbook at /admin/style/components, admins only; the
# engine's router constraint answers everyone else 404). studio-engine never
# requires lookbook: an app opts in by bundling it, and the hub runs it in
# production too, with Studio.lookbook_in_production in
# config/initializers/studio.rb. Alex McRitchie approved the cost on 2026-10-06: about
# 28 MB per process that boots the app.
#
# It MUST stay AFTER studio-engine and OUTSIDE any group. Bundler.require loads
# gems in this file's order, and ViewComponent has to decide its preview routes
# before Lookbook turns previews on; listed first, the engine warns at boot.
# test/lib/gemfile_lookbook_order_test.rb holds both rules.
gem "lookbook", "~> 2.3"

# Pin the majors this app already runs so an engine bump cannot carry a new one
# in silently. studio-engine declares `redis >= 4.0.1` with NO upper bound — the
# unbounded dependency rubygems warns about at build time — so bundler re-resolves
# it on every engine version change; `--conservative` and `--strict` both still
# floated redis 5.4.1 -> 6.0.0, a MAJOR, inside a banner change. `~> 5.4` is the
# guard that stopped it.
#
# `resend ~> 1.6` raises the FLOOR, it does not add a ceiling: the engine already
# caps resend at `~> 1.1` (< 2.0). Do not copy it as the template for guarding a
# major — that needs a bound tighter than the gemspec's.
#
# Lift either one deliberately, in its own task, with the suite behind it.
gem "redis", "~> 5.4"
gem "resend", "~> 1.6"
