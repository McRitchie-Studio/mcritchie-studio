# /applications: the apps a signed-in user owns (all of them for an admin), and
# one app's page with its health and its CTO (docs/agents/system/app-owners.md).
#
# Past the AdminWall (SIGNED_IN), every action answers 404, never 403, unless the
# viewer owns that app or is an admin: an app a viewer does not own does not
# exist for them, so an unannounced app's slug never leaks.
#
# show, pipeline and the CTO chat (CtoChatsController#show) are one page with three
# tabs, Overview | Pipeline | Chat, under one header (applications/_page_header,
# ApplicationsHelper#app_page_tabs; task app-page-tabs). Each keeps its own URL.
#
#   index   the visible apps, split by ApplicationsWatchList into live apps
#           (left) and apps pending launch (right); 404 for a viewer who owns none
#   show    the Overview tab: a lazy health frame, the CTO card, and the
#           brand kits it takes with their status (BrandKitApp; Applied, Kit
#           changed or Not applied), the brand linked to /branding_kits for an admin
#   health  the frame: the app's health for the last morning window, cached;
#           `?compact=1` is the one-badge cell the index lazy-loads per live app
#   usage   JSON: this month's CTO usage meter and today's totals (AgentUsage,
#           docs/agents/system/agent-usage.md); owner or admin, like the page.
#           Dollars are an admin's: an owner reads tokens and the meter only
#   usage_cap  admin only: the app's package tier and the per-app cap lift
#   pipeline  the Pipeline tab: the app's tasks by lane, read-only (ClientPipeline,
#           docs/agents/system/client-pipeline.md): sanitized for an owner, with
#           PR links for an admin; an unannounced app is a 404 to all but admins
class ApplicationsController < ApplicationController
  HEALTH_TTL = 15.minutes

  before_action :load_app, only: %i[show health usage usage_cap pipeline]
  before_action :require_admin_for_cap, only: :usage_cap

  def index
    @apps = AppOwnership.visible_apps(current_user).to_a
    raise ActiveRecord::RecordNotFound, "no visible apps" if @apps.empty?

    @admin = AppOwnership.admin?(current_user)
    @list = ApplicationsWatchList.build(@apps, admin: @admin)
    ctos = AppOwnership.ctos
    client_ctos = AppCto.for_apps(@apps.map(&:slug))
    @ctos = @apps.to_h { |app| [ app.slug, AppOwnership.cto_for_app(app.slug, ctos: ctos, client_ctos: client_ctos) ] }
  end

  def show
    @cto = AppOwnership.cto_for_app(@app.slug)
    @admin = AppOwnership.admin?(current_user)
    @owners = @app.memberships.owners.includes(:user).map(&:user) if @admin
    @meter = viewer_meter
    @today = viewer_totals(usage_today(@meter))
    @kit_links = @app.brand_kit_apps.order(:brand).to_a
    @kits = BrandKit.where(brand: @kit_links.map(&:brand)).index_by(&:brand)
  end

  def pipeline
    @admin = AppOwnership.admin?(current_user)
    # One rule for the 404 and the hidden Pipeline tab (ApplicationsHelper), so the two never drift.
    raise ActiveRecord::RecordNotFound, "no such app" if helpers.app_pipeline_hidden?(@app, admin: @admin)

    @pipeline = ClientPipeline.build(@app, admin: @admin)
  end

  def usage
    meter = viewer_meter
    render json: { data: meter.as_json.merge("today" => viewer_totals(usage_today(meter)).as_json) }
  end

  # The admin's two levers: the tier (a config/workspace_packages.yml key, or
  # none) and the lift, which makes the app unlimited until it is cleared. Each
  # lever moves only when its field is sent: a write without `package_tier`
  # keeps the tier (blank clears it, "No tier"), and one without `lifted` keeps
  # the lift.
  def usage_cap
    sent_tier = params[:usage_cap].respond_to?(:key?) && params[:usage_cap].key?(:package_tier)
    tier = sent_tier ? params.dig(:usage_cap, :package_tier).presence : @app.package_tier
    unless tier.nil? || WorkspacePackage.keys.include?(tier)
      return redirect_to application_path(@app.slug), alert: "Unknown tier.", status: :see_other
    end

    sent_lift = params[:usage_cap].respond_to?(:key?) && params[:usage_cap].key?(:lifted)
    lift = sent_lift ? ActiveModel::Type::Boolean.new.cast(params.dig(:usage_cap, :lifted)) : @app.cto_cap_lifted_at.present?
    attrs = { package_tier: tier }
    attrs.merge!(cto_cap_lifted_at: Time.current, cto_cap_lifted_by: current_user.email) if lift && @app.cto_cap_lifted_at.nil?
    attrs.merge!(cto_cap_lifted_at: nil, cto_cap_lifted_by: nil) unless lift
    saved = rescue_and_log(target: @app) { @app.update(attrs) }
    if saved
      redirect_to application_path(@app.slug), notice: "Usage: #{tier || 'no tier'}, cap #{lift ? 'lifted' : 'on'}.", status: :see_other
    else
      redirect_to application_path(@app.slug), alert: "Not saved: #{@app.errors.full_messages.to_sentence}.", status: :see_other
    end
  end

  # The health frame. One read per app per HEALTH_TTL: the hub reads itself in
  # process; any other app answers its token-gated /_studio/health_report, and
  # an app with no HEALTH_TOKEN_<SLUG> is "not wired" and is never fetched.
  def health
    @catalog_entry = DailyAppReport.apps.find { |entry| entry.slug == @app.slug }
    @ending = DailyAppReport.window_end
    @health = if @catalog_entry
      Rails.cache.fetch([ "applications/health", @app.slug, @ending.to_i ], expires_in: HEALTH_TTL) do
        DailyAppReport.health_for(@catalog_entry, @ending, fetcher: DailyAppReport::Fetcher.new, env: ENV)
      end
    end
    render params[:compact].present? ? "health_compact" : "health", layout: false
  end

  private

  # This month's meter as this viewer may read it: an admin sees dollars, an
  # owner sees tokens and the meter only.
  def viewer_meter
    meter = AgentUsage.meter(@app)
    AppOwnership.admin?(current_user) ? meter : meter.without_cost
  end

  def viewer_totals(totals) = AppOwnership.admin?(current_user) ? totals : totals.without_cost

  def usage_today(meter)
    return AgentUsage::Totals.zero unless meter.domain

    AgentUsage.daily(meter.domain, days: 1).last&.last || AgentUsage::Totals.zero
  end

  # The backstop under the AdminWall, which already turns a non-admin's write
  # away with a redirect before this runs: anyone who still reaches it without
  # being an admin gets the same 404 as a stranger.
  def require_admin_for_cap
    raise ActiveRecord::RecordNotFound, "no such app" unless AppOwnership.admin?(current_user)
  end

  def load_app
    @app = App.find_by(slug: params[:slug])
    raise ActiveRecord::RecordNotFound, "no such app" unless @app && AppOwnership.manage_app?(current_user, @app.slug)
  end
end
