require "test_helper"

class LinkTreeHelperTest < ActiveSupport::TestCase
  include LinkTreeHelper

  test "sidebar links include hover emoji transitions" do
    self.admin_enabled = true

    links = sidebar_link_sections.flat_map { |section| section.fetch(:links) }

    assert links.any? { |link| link[:label] == "Turf Monster" && link[:hover_emoji].present? }
    assert links.all? { |link| link[:hover_emoji].present? }, "expected every sidebar link to define hover_emoji"
  end

  test "the admin page starts with the site admin links and omits the removed devops page" do
    self.admin_enabled = true

    sections = admin_link_sections
    links = sections.flat_map { |section| section.fetch(:links) }

    assert_equal "Site", sections.first.fetch(:title)
    assert_equal ["Admin dashboard", "Deployments", "Theme", "Design System", "Schema", "Logos", "Emails", "Link preview", "Assets"], sections.first.fetch(:links).map { |link| link.fetch(:label) }
    refute links.any? { |link| link[:href] == "/devops" || link[:label] == "DevOps" }
  end

  # [unit] task combine-admin-sidebar-links-into-a-single-admin-page: the admin
  # sections fold into one Admin link to /admin/links. The section stays flagged
  # admin, because that flag is what keeps the engine treating this sidebar as the
  # admin menu (the dropdown stays off and the Geo signpost stays here).
  test "[unit] an admin's sidebar leads with one Admin link to /admin/links in place of the admin sections" do
    self.admin_enabled = true

    sections = sidebar_link_sections
    entry = sections.first

    assert_equal "Manage", entry.fetch(:title)
    assert entry.fetch(:admin), "the entry section must stay admin-flagged for the engine"
    assert_equal [ [ "Admin", "/admin/links" ] ], entry.fetch(:links).map { |link| link.values_at(:label, :href) }
    assert entry.fetch(:links).first[:hover_emoji].present?
    assert_equal [ entry ], sections.select { |section| section[:admin] }, "only the entry section is admin-flagged"

    admin_titles = admin_link_sections.map { |section| section.fetch(:title) }
    assert_empty sections.map { |section| section.fetch(:title) } & admin_titles,
                 "no admin section may stay in the sidebar"
    admin_hrefs = admin_link_sections.flat_map { |section| section.fetch(:links) }.map { |link| link.fetch(:href) }
    sidebar_hrefs = sections.flat_map { |section| section.fetch(:links) }.map { |link| link.fetch(:href) }
    assert_empty sidebar_hrefs & admin_hrefs, "every admin destination now lives on /admin/links"
    assert_equal "/admin/links", Rails.application.routes.url_helpers.admin_links_path
  end

  # [unit] Nothing is lost in the fold: the page holds every destination the
  # admin sidebar sections held, which is every page of a group: admin section.
  test "[unit] the admin page lists every page of every admin sidebar section, in registry order" do
    self.admin_enabled = true

    expected = Navigation.sidebar(:admin).map { |section| [ section.title, section.pages.map(&:label) ] }
    assert_equal expected, admin_link_sections.map { |section| [ section.fetch(:title), section.fetch(:links).map { |link| link.fetch(:label) } ] }
    assert_equal %w[Site Clients Email Finance Ops Data Video], expected.map(&:first)
  end

  test "[unit] a non-admin's sidebar carries no Admin entry" do
    [ false, true ].each do |signed_in|
      self.admin_enabled = false
      self.logged_in_enabled = signed_in
      sections = sidebar_link_sections

      refute sections.any? { |section| section[:admin] }, "signed_in=#{signed_in}"
      refute sections.flat_map { |section| section.fetch(:links) }.any? { |link| link[:href] == "/admin/links" }
    end
  end

  # The adoption of the engine's standard email page: the sidebar points at the
  # shared /admin/emails, not the retired /admin/email_images fork. Asserted on
  # the href because the label alone would still pass if the link were repointed.
  test "the admin page links the shared emails page, not the retired image page" do
    self.admin_enabled = true

    links = admin_link_sections.flat_map { |section| section.fetch(:links) }
    emails = links.find { |link| link[:label] == "Emails" }

    assert emails, "the Site section should carry an Emails link"
    assert_equal "/admin/emails", emails.fetch(:href)
    refute links.any? { |link| link[:href] == "/admin/email_images" }
  end

  # task hub-adopts-link-preview: the engine's site-identity page (studio-engine
  # 0.82) is reached from the hub's own admin menu. The second assertion pins the
  # stubbed href to the route the engine actually draws in this app.
  test "the admin page links the engine link preview page" do
    self.admin_enabled = true

    preview = admin_link_sections.flat_map { |section| section.fetch(:links) }.find { |link| link[:label] == "Link preview" }

    assert_equal "/admin/link_preview", preview&.fetch(:href)
    assert_equal "/admin/link_preview", Rails.application.routes.url_helpers.admin_link_preview_path
  end

  test "the admin page links the object store browser" do
    self.admin_enabled = true

    assets = admin_link_sections.flat_map { |section| section.fetch(:links) }.find { |link| link[:label] == "Assets" }

    assert_equal "/assets", assets&.fetch(:href)
    assert_equal "/assets", Rails.application.routes.url_helpers.asset_browser_path
  end

  # task contacts-admin-page: the mailing list sits beside the broadcasts sent to it.
  test "the admin page has a Finance section that links the books review page" do
    self.admin_enabled = true

    finance = admin_link_sections.find { |section| section[:title] == "Finance" }

    assert finance, "expected an admin Finance section"
    assert_equal [ [ "Books", "/books" ] ], finance.fetch(:links).map { |link| link.values_at(:label, :href) }
    assert_equal "/books", Rails.application.routes.url_helpers.books_path
  end

  test "the admin page has an Email section with Broadcasts then Contacts" do
    self.admin_enabled = true

    email = admin_link_sections.find { |section| section[:title] == "Email" }

    assert email, "expected an admin Email section"
    assert_equal [ "/broadcasts", "/contacts", "/broadcasts/analytics" ], email.fetch(:links).map { |link| link.fetch(:href) }
  end

  test "the admin page includes the Activities feed link" do
    self.admin_enabled = true

    links = admin_link_sections.flat_map { |section| section.fetch(:links) }
    activities = links.find { |link| link[:label] == "Activities" }

    assert activities, "expected an Activities link in the admin sidebar"
    assert_equal "🎭", activities[:emoji]
    assert_equal "/agents/activities", activities[:href]
  end

  # THE MODEL PIPELINE BOARD IS REACHABLE BY CLICKING. The same argument the person page
  # makes for the model page it links to: a surface only reachable by knowing a URL is a
  # surface the operator does not have.
  test "the Studio section links the model pipeline board" do
    self.admin_enabled = true
    self.logged_in_enabled = true

    models = public_link_sections.flat_map { |section| section.fetch(:links) }
                                 .find { |link| link[:label] == "Models" }

    assert models, "expected a Models link in the Studio section"
    assert_equal "/model_pipeline", models.fetch(:href)
    assert models[:hover_emoji].present?
  end

  test "the Studio section links the body archetypes beside the model pipeline" do
    self.admin_enabled = true
    self.logged_in_enabled = true

    labels = public_link_sections.flat_map { |section| section.fetch(:links) }.map { |link| link[:label] }
    archetypes = public_link_sections.flat_map { |section| section.fetch(:links) }
                                     .find { |link| link[:label] == "Body archetypes" }

    assert archetypes, "expected a Body archetypes link"
    assert_equal "/body-archetypes", archetypes.fetch(:href)
    assert_equal labels.index("Models") + 1, labels.index("Body archetypes")
  end

  test "public (non-admin) sidebar omits the Activities admin link" do
    self.admin_enabled = false

    links = sidebar_link_sections.flat_map { |section| section.fetch(:links) }

    refute links.any? { |link| link[:label] == "Activities" }
  end

  # [component] The engine's living style guide (/admin/style) is reachable from
  # the admin sidebar, and the engine-provided route resolves in this host app.
  test "the admin page exposes the Design System page link" do
    self.admin_enabled = true

    links = admin_link_sections.flat_map { |section| section.fetch(:links) }
    design_system = links.find { |link| link[:label] == "Design System" }

    assert design_system, "expected a Design System link in the admin sidebar"
    assert_equal admin_style_path, design_system.fetch(:href)
    assert_equal "🎨", design_system.fetch(:emoji)
    assert design_system.fetch(:hover_emoji).present?, "expected a hover_emoji on the Design System link"

    # The canonical /admin/style route is bundled by studio-engine (0.18+) — confirm
    # it resolves here. The legacy /admin/design_system route still 301-redirects.
    assert_equal "/admin/style", Rails.application.routes.url_helpers.admin_style_path
  end

  test "the admin page links Deployments to the deploy lane board" do
    self.admin_enabled = true

    links = admin_link_sections.flat_map { |section| section.fetch(:links) }
    deployments = links.find { |link| link[:label] == "Deployments" }

    assert deployments, "expected an admin Deployments link"
    assert_equal deployments_path, deployments.fetch(:href)
  end

  test "public sidebar omits the admin Deployments link" do
    self.admin_enabled = false

    labels = sidebar_link_sections.flat_map { |section| section.fetch(:links) }.map { |link| link[:label] }

    refute_includes labels, "Deployments"
  end

  test "logged-out sidebar shows only the public sections" do
    self.admin_enabled = false
    self.logged_in_enabled = false

    sections = sidebar_link_sections

    assert_equal ["Account", "NFL", "Services", "Apps"], sections.map { |section| section.fetch(:title) }
    labels = sections.flat_map { |section| section.fetch(:links) }.map { |link| link[:label] }
    refute_includes labels, "Studio dashboard"
    refute_includes labels, "Admin dashboard"
    refute_includes labels, "Agents"
    refute_includes labels, "Builders"
    refute_includes labels, "Teams"
    refute_includes labels, "People"
  end

  test "the App Builder, the packages page and integrations are linked for everyone, signed in or not" do
    self.admin_enabled = false
    [ false, true ].each do |signed_in|
      self.logged_in_enabled = signed_in
      services = sidebar_link_sections.find { |section| section.fetch(:title) == "Services" }

      assert services, "customers must reach /build and /packages without an account (signed_in=#{signed_in})"
      assert_equal [ "/build", "/packages", "/integrations" ], services.fetch(:links).map { |link| link.fetch(:href) }
      assert_equal "App Builder", services.fetch(:links).first.fetch(:label)
    end
  end

  test "the admin page has a Clients section: app requests, stack and credentials" do
    self.admin_enabled = true
    self.logged_in_enabled = true

    clients = admin_link_sections.find { |section| section.fetch(:title) == "Clients" }

    assert clients, "admins should see a Clients section"
    assert_equal [ "/build/requests", "/stack", "/credentials" ], clients.fetch(:links).map { |link| link.fetch(:href) }
  end

  test "non-admins never see the Clients section" do
    self.admin_enabled = false
    self.logged_in_enabled = true

    refute sidebar_link_sections.any? { |section| section.fetch(:title) == "Clients" }
  end

  test "a signed-in non-admin sees only the public sections" do
    self.admin_enabled = false
    self.logged_in_enabled = true

    assert_equal ["NFL", "Services", "Apps"], sidebar_link_sections.map { |section| section.fetch(:title) }
  end

  test "the admin's link hub reveals Studio with Agents and Builders together" do
    self.admin_enabled = true
    self.logged_in_enabled = true

    sections = public_link_sections
    studio = sections.find { |section| section.fetch(:title) == "Studio" }

    assert studio, "expected a Studio section for admins"
    labels = studio.fetch(:links).map { |link| link.fetch(:label) }
    assert_includes labels, "Agents"
    assert_includes labels, "Builders"
    assert_equal labels.index("Agents") + 1, labels.index("Builders"),
      "Builders should sit right after Agents"
    other_titles = sections.reject { |section| section.fetch(:title) == "Studio" }.map { |section| section.fetch(:title) }
    assert_equal ["NFL", "Directory", "Services", "Apps"], other_titles
  end

  test "[unit] an admin's Studio section links Applications right after the dashboard; a signed-in non-admin's does not" do
    self.admin_enabled = true
    self.logged_in_enabled = true
    studio = public_link_sections.find { |section| section.fetch(:title) == "Studio" }
    hrefs = studio.fetch(:links).map { |link| link.fetch(:href) }
    assert_equal [ "/dashboard", "/applications" ], hrefs.first(2)

    self.admin_enabled = false
    all_hrefs = public_link_sections.flat_map { |section| section.fetch(:links) }.map { |link| link.fetch(:href) }
    assert_not_includes all_hrefs, "/applications", "the registry entry is an admin's; an owner's link is their own"
  end

  # task public-nfl-cards-stay-public: both NFL links are public pages, so the
  # section is no longer hidden from visitors; the walled Directory still is.
  test "visitors get the public NFL section and never the Directory" do
    self.admin_enabled = false
    self.logged_in_enabled = false

    nfl = public_link_sections.find { |section| section.fetch(:title) == "NFL" }

    assert nfl, "a visitor should see the NFL section"
    assert_equal [ "/nfl", "/games/2026" ], nfl.fetch(:links).map { |link| link.fetch(:href) }
    refute public_link_sections.any? { |section| section.fetch(:title) == "Directory" }
  end

  # The navbar carries no sign-in link, so a visitor finds Log in at the top of
  # the sidebar (/tasks/drop-hero-meet-alex); a signed-in user does not.
  test "a visitor's sidebar leads with Log in; a signed-in user's has none" do
    first = sidebar_link_sections.first
    assert_equal "Account", first.fetch(:title)
    assert_equal [ [ "Log in", "/login" ] ], first.fetch(:links).map { |link| link.values_at(:label, :href) }

    self.logged_in_enabled = true
    self.current_user = nil
    refute sidebar_link_sections.any? { |section| section[:title] == "Account" }
    refute sidebar_link_sections.flat_map { |section| section.fetch(:links) }.any? { |link| link[:href] == "/login" }
  end

  private

  attr_accessor :admin_enabled, :logged_in_enabled, :current_user

  def admin?
    !!admin_enabled
  end

  # An admin is always signed in.
  def logged_in?
    !!(logged_in_enabled || admin_enabled)
  end

  test "the Studio section links the source videos beside the body archetypes" do
    self.admin_enabled = true
    self.logged_in_enabled = true

    links = public_link_sections.flat_map { |section| section.fetch(:links) }
    labels = links.map { |link| link[:label] }
    videos = links.find { |link| link[:label] == "Videos" }

    assert videos, "expected a Videos link"
    assert_equal "/videos", videos.fetch(:href)
    assert_equal labels.index("Body archetypes") + 1, labels.index("Videos")
  end

  def dashboard_path = "/dashboard"
  def applications_path = "/applications"
  def logos_path = "/logos"
  def agents_path = "/agents"
  def builders_path = "/builders"
  def tasks_path = "/tasks"
  def news_index_path = "/news"
  def contents_path = "/contents"
  # ADDING A PAGE TO THE SIDEBAR IN config/navigation.yml MEANS ADDING ITS STUB HERE.
  # This class is an ActiveSupport::TestCase and includes the helper directly, so no
  # route helper is defined for it: a new link raises NoMethodError in every test in
  # this file.
  def model_pipeline_path = "/model_pipeline"
  def body_archetypes_path = "/body-archetypes"
  def videos_path = "/videos"
  def broadcasts_path = "/broadcasts"
  def contacts_path = "/contacts"
  def broadcast_analytics_path = "/broadcasts/analytics"
  def nfl_hub_path = "/nfl"
  def games_season_path(year) = "/games/#{year}"
  def teams_path = "/teams"
  def people_path = "/people"
  def docs_path = "/docs"
  def packages_path = "/packages"
  def integrations_path = "/integrations"
  def build_path = "/build"
  def login_path = "/login"
  def build_requests_path = "/build/requests"
  def stack_path = "/stack"
  def credentials_path = "/credentials"
  def books_path = "/books"
  def deployments_path = "/deployments"
  def admin_dashboard_path = "/admin"
  def admin_links_path = "/admin/links"
  def admin_theme_path = "/admin/theme"
  def admin_style_path = "/admin/style"
  def admin_design_system_path = "/admin/design_system"
  def admin_schema_path = "/admin/schema"
  def admin_emails_path = "/admin/emails"
  def admin_link_preview_path = "/admin/link_preview"
  def asset_browser_path = "/assets"
  def admin_tiktok_path = "/admin/tiktok"
  def admin_google_path = "/admin/google"
  def admin_fathom_path = "/admin/fathom"
  def activities_agents_path = "/agents/activities"
  def admin_ai_builder_multiple_path = "/admin/ai_builder_multiple"
  def workflow_news_index_path = "/news/workflow"
  def merge_people_path = "/people/merge"
  def duplicates_people_path = "/people/duplicates"
  def alt_videos_path = "/alt_videos"
  def error_logs_path = "/error_logs"
  def admin_agent_messages_path = "/admin/agent_messages"
  def admin_report_destinations_path = "/admin/report_destinations"
  def admin_csp_reports_path = "/admin/csp_reports"
  # [component] The owner section (AppOwnership.sidebar_links): first in the
  # sidebar, one app and one CTO by name, two of each as Applications and Agents,
  # absent for a signed-in user who owns nothing and for a visitor.
  test "[component] an owner's sidebar opens with their app and CTO by name, or Applications and Agents for two" do
    owner = User.create!(email: "sidebar-owner@example.com", name: "Sidebar Owner", role: "viewer")
    cyvasse = App.create!(slug: "cyvasse", name: "Cyvasse", emoji: "🐉", color: "#DC2626", position: 5)
    AppMembership.create!(app: apps(:turf_monster), user: owner)
    self.admin_enabled = false
    self.logged_in_enabled = true
    self.current_user = owner

    first = sidebar_link_sections.first
    assert_equal "Your apps", first.fetch(:title)
    assert_equal [ [ "Turf Monster", "/applications/turf-monster" ], [ "Pipeline", "/applications/turf-monster/pipeline" ],
                   [ "Turf", "/agents/turf-monster/settings" ] ],
                 first.fetch(:links).map { |link| [ link.fetch(:label), link.fetch(:href) ] }
    assert first.fetch(:links).all? { |link| link[:hover_emoji].present? }

    AppMembership.create!(app: cyvasse, user: owner)
    assert_equal [ "Applications", "Agents" ], sidebar_link_sections.first.fetch(:links).map { |link| link.fetch(:label) }

    self.current_user = User.create!(email: "sidebar-none@example.com", name: "No Apps", role: "viewer")
    assert_equal [ "NFL", "Services", "Apps" ], sidebar_link_sections.map { |section| section.fetch(:title) }

    self.logged_in_enabled = false
    self.current_user = nil
    refute sidebar_link_sections.any? { |section| section.fetch(:title) == "Your apps" }
  end
end
