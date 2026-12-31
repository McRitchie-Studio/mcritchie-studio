module Api
  module V1
    # Tooling sessions (docs/agents/agents/steffon/sops/tool-root-key.md): the mint
    # a tool calls, and the check the app the tool calls makes.
    #
    #   POST /api/v1/tool_sessions          Authorization: Bearer <root key>
    #        { tool, caller, scope (optional; must match the registry) }
    #        201 { token, session: { slug, soul, tool, scope, app, caller, expires_at, label } }
    #        401 bad_root_key · 403 tool_not_registered · 422 bad_body, wrong_scope
    #   POST /api/v1/tool_sessions/verify   no bearer; { token, scope, app, endpoint }
    #        200 { active: true, session, soul, tool, scope, app, caller, expires_at, label }
    #        200 { active: false, code, message }
    #            code: expired, revoked, unknown, wrong_scope, wrong_app
    #
    # A refusal is JSON `{ error, code }`. A root key reaches the mint and nothing
    # else; the hub holds only its digest (ToolRootKey). The check answers live from
    # the row on every call and logs one ToolSessionUse per session checked (an
    # unknown token gets a log line, not a row). No token and no key is
    # logged: `token` is a filtered parameter and the log lines name slugs only.
    # Both doors are throttled per address (config/initializers/rack_attack.rb).
    class ToolSessionsController < BaseController
      skip_before_action :authenticate_api!

      MESSAGES = {
        "expired" => "the tooling session expired; mint a new one",
        "revoked" => "the tooling session was revoked; mint a new one",
        "unknown" => "the token names no tooling session; mint a new one",
        "wrong_scope" => "the tooling session does not carry the scope this endpoint needs",
        "wrong_app" => "the tooling session was minted for another app"
      }.freeze

      def create
        key = ToolRootKey.authenticate(bearer)
        return refuse("bad_root_key", "the root key is unknown or revoked", :unauthorized) unless key

        tool = params[:tool].to_s.strip
        caller_name = params[:caller].to_s.strip
        if tool.empty? || caller_name.empty? || !params[:tool].is_a?(String) || !params[:caller].is_a?(String)
          return refuse("bad_body", "the body needs `tool` and `caller`, each a string", :unprocessable_entity)
        end

        entry = ToolRegistry.for_soul(key.soul, tool)
        unless entry
          return refuse("tool_not_registered", "#{tool} is not registered under #{key.soul} in config/tools.yml", :forbidden)
        end
        if params[:scope].present? && params[:scope].to_s != entry.scope
          return refuse("wrong_scope", "#{tool} carries the scope #{entry.scope}, not #{params[:scope].to_s.first(80)}",
                        :unprocessable_entity)
        end

        session = AgentSession.mint_tool!(root_key: key, tool: tool, caller: caller_name)
        Rails.logger.info("[tool-session] minted #{session.slug} (#{session.label}) for #{session.tool_caller.inspect}")
        render json: { token: session.token, session: session.tool_summary }, status: :created
      end

      def verify
        session = AgentSession.from_token(params[:token])
        session = nil unless session&.tool?
        code = session ? session.tool_refusal(scope: params[:scope], app: params[:app]) : "unknown"
        # A token that names no tooling session writes no row: this door takes no
        # bearer, so a row per junk token would let any caller fill the table.
        if session
          ToolSessionUse.create!(agent_session: session, app: params[:app], endpoint: params[:endpoint],
                                 outcome: code || ToolSessionUse::ACTIVE)
        else
          Rails.logger.info("[tool-session] check of an unknown token for #{params[:app].to_s.first(80).inspect}")
        end
        return render(json: { active: false, code: code, message: MESSAGES.fetch(code) }) if code

        # `scope` is the string the caller asked for; the two are equal here.
        render json: session.tool_summary.except("slug").merge("active" => true, "session" => session.slug,
                                                               "scope" => params[:scope].to_s)
      end

      private

      def bearer = request.headers["Authorization"].to_s[/\ABearer\s+(\S+)\z/, 1]

      def refuse(code, message, status)
        render json: { error: message, code: code }, status: status
      end
    end
  end
end
