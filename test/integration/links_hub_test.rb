require "test_helper"

class LinksHubTest < ActionDispatch::IntegrationTest
  test "public /links shows only the Apps section behind the session wall" do
    get links_path
    assert_response :success
    assert_select "h1", "Links"
    assert_match "Turf Monster", response.body
    # Studio and Directory links are admin-only; NFL is public (public_nfl_links_test.rb)
    assert_select "a[href=?]", dashboard_path, count: 0
  end

  # A `reserved` satellite holds its port range and registry row but is not
  # linked, so the public Apps section must not draw it. rolio is archived in
  # config/apps.yml and reserved in config/satellites.yml; Turf Monster is the
  # active control that does render.
  test "[integration] a reserved satellite stays off the public Apps section" do
    rolio = Satellite.find("rolio")
    assert rolio, "precondition: rolio is registered in config/satellites.yml"
    assert_equal "reserved", rolio.status

    get links_path
    assert_response :success
    assert_match "Turf Monster", response.body, "control: an active satellite does render"
    assert_no_match "Rolio", response.body
    assert_select "a[href^=?]", rolio.url_for, count: 0
  end

  test "anonymous link sidebar exposes only the public Apps section" do
    get links_path
    assert_response :success
    assert_select "button[data-link-sidebar-trigger][aria-controls=?]", "studio-link-sidebar studio-link-sidebar-mobile"
    # Apps (satellites) stays public; the emoji-swap proves the Turf Monster link rendered
    assert_select "#studio-link-sidebar .studio-emoji-swap"
    # Studio is behind the session wall
    assert_select "#studio-link-sidebar a[href=?]", dashboard_path, count: 0
  end

  test "link sidebar panel renders the slide-in transition markup" do
    get links_path
    assert_response :success
    # The panel must slide in from off-screen right (translate-x-full -> translate-x-0),
    # not pop into place. Guards against a re-removal of the transition (see #33,
    # which stripped it to fix a browser-back snapshot bug).
    assert_match 'x-transition:enter-start="translate-x-full"', response.body
    assert_match 'x-transition:enter-end="translate-x-0"', response.body
    assert_match 'x-transition:leave-end="translate-x-full"', response.body
  end

  test "anonymous visitor cannot reach /admin/links" do
    get admin_links_path
    assert_response :redirect # require_authentication bounces anon
  end

  test "logged-in non-admin is redirected from /admin/links" do
    log_in_as users(:viewer)
    get admin_links_path
    assert_redirected_to root_path # require_admin -> root with "Not authorized"
  end

  test "admin sees the admin hub" do
    log_in_as users(:alex) # role: admin
    get admin_links_path
    assert_response :success
    assert_select "h1", "Admin"
    assert_select "main a[href=?]", admin_dashboard_path
    # The hub's only On-chain link was the Signing Console, and the section went
    # with it (/tasks/retire-signing-console). Turf Monster is the web3 hub, so
    # this one must not grow back.
    assert_no_match "Signing Console", response.body
  end

  test "the cog and the identity both toggle the admin link sidebar" do
    log_in_as users(:alex)
    get dashboard_path
    assert_response :success
    assert_select "button[data-link-sidebar-trigger][aria-controls=?]", "studio-link-sidebar studio-link-sidebar-mobile"
    assert_select "[data-nav-account][data-profile-image-toggle][aria-controls=?] [data-nav-name]",
                  "studio-link-sidebar studio-link-sidebar-mobile", text: Studio.navbar_user_name_for(users(:alex))
    assert_select "#studio-link-sidebar .studio-emoji-swap-hover"
  end

  # [integration] task combine-admin-sidebar-links-into-a-single-admin-page: the
  # rendered sidebar carries one Admin link where the admin sections were, and
  # the page it opens carries every one of their destinations, by section.
  test "[integration] an admin's sidebar has one Admin link and the page it opens has every admin destination" do
    log_in_as users(:alex)
    get dashboard_path
    assert_response :success

    assert_select "#studio-link-sidebar a[href=?]", admin_links_path, count: 1, text: /Admin/
    admin_pages = Navigation.sidebar(:admin).flat_map(&:pages)
    admin_pages.each do |page|
      assert_select "#studio-link-sidebar a[href=?]", page.path(self), { count: 0 },
                    "#{page.label} should have moved from the sidebar to /admin/links"
    end
    # The entry stays an admin-flagged section, so the engine keeps the Geo
    # signpost in this panel and keeps the navbar's admin dropdown off.
    assert_select "#studio-link-sidebar", text: /Geo/

    get admin_links_path
    assert_response :success
    Navigation.sidebar(:admin).each do |section|
      assert_select "main section h2", text: section.title
      assert_select "main nav[aria-label=Sections] a[href=?]", "#links-#{section.title.parameterize}"
    end
    admin_pages.each { |page| assert_select "main a[href=?]", page.path(self) }
  end

  test "[integration] a signed-in non-admin's sidebar has no Admin link" do
    log_in_as users(:viewer)
    get links_path
    assert_response :success
    assert_select "#studio-link-sidebar a[href=?]", admin_links_path, count: 0
  end
end
