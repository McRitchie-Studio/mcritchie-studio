# Intuit's required disclosure for the QuickBooks integration. Intuit's
# Developer Group (support reply, 2026-12-05) named the wording "provided by
# Intuit Payments Inc." for both marketing and product material; it named no
# place on the page and no logo, so it is plain text: on /admin/quickbooks under
# the intro, and on the /integrations QuickBooks card above its action row.
#
# INTUIT_BRANDING is the off switch: unset or anything but "false" shows the
# line; INTUIT_BRANDING=false hides every copy of it. It is read on each
# request, so `heroku config:set INTUIT_BRANDING=false` turns it off with the
# config change's restart and no deploy.
module IntuitBrandingHelper
  INTUIT_DISCLOSURE = "QuickBooks services provided by Intuit Payments Inc.".freeze

  def intuit_branding?
    ENV.fetch("INTUIT_BRANDING", "true").strip.downcase != "false"
  end

  def intuit_disclosure(css: "text-xs text-muted")
    return unless intuit_branding?

    tag.p(INTUIT_DISCLOSURE, class: css, data: { test: "intuit-disclosure" })
  end
end
