# frozen_string_literal: true

require "test_helper"

# [integration] The branding kits were at /logos until task east-49th-branding-kit. Every old URL redirects to the same
# path under /branding_kits, query kept: 301 for a GET, 308 for any other verb (config/routes.rb).
class LogosRedirectTest < ActionDispatch::IntegrationTest
  def assert_moved(verb, old)
    public_send(verb, old)
    assert_response (verb == :get ? 301 : 308), "#{verb.upcase} #{old}"
    assert_equal "http://www.example.com#{old.sub('/logos', '/branding_kits')}", response.location, "#{verb.upcase} #{old}"
  end

  test "[integration] every branding kits route is reachable from its old /logos path, file endings and query kept" do
    walked = Rails.application.routes.routes.filter_map do |route|
      path = route.path.spec.to_s.sub("(.:format)", "")
      [route.verb.presence || "GET", path.gsub(/:\w+/, "x")] if path.start_with?("/branding_kits")
    end.uniq
    assert_operator walked.size, :>=, 13, "control: the branding kits routes are drawn"
    walked.each { |verb, path| assert_moved verb.downcase.to_sym, path.sub("/branding_kits", "/logos") }

    assert_moved :get, "/logos?context=watermark&download_format=svg"
    assert_moved :get, "/logos/turf?type=stacked&form=two_line"
    assert_moved :get, "/logos/welding_v2/kit/navbar-dark.svg?download=1"
  end

  test "[integration] the hop tells a visitor nothing, and an admin lands on the page" do
    get "/logos/east49"
    follow_redirect!
    assert_redirected_to "/login"

    log_in_as users(:alex)
    get "/logos/east49?type=stacked"
    follow_redirect!
    assert_response :success
    assert_equal "/branding_kits/east49?type=stacked", request.fullpath
  end

  test "[integration] only the section's own prefix moves" do
    get "/logosx"
    assert_response :not_found
  end
end
