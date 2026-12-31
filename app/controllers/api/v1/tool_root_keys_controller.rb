module Api
  module V1
    # Where bin/tool-root-key records a soul's root key on the hub
    # (docs/agents/agents/steffon/sops/tool-root-key.md). Admin session only. The
    # body carries the key's SHA-256 digest, never the key.
    #
    #   POST /api/v1/tool_root_keys          { soul, digest }  201; 409 root_key_exists
    #   POST /api/v1/tool_root_keys/rotate   { soul, digest }  200, with revoked_sessions
    #   GET  /api/v1/tool_root_keys/:soul    the live key's digest and dates; 404 none
    class ToolRootKeysController < BaseController
      before_action :require_admin_session_only!

      def show
        key = ToolRootKey.live_for(params[:soul])
        return render_error("#{params[:soul]} holds no live root key", status: :not_found, error_code: "NOT_FOUND") unless key

        render_data(key.summary)
      end

      def create
        key = ToolRootKey.register!(soul: params[:soul], digest: params[:digest])
        Rails.logger.info("[tool-session] root key registered for #{key.soul} by #{current_agent_session.soul}")
        render_data(key.summary, status: :created)
      rescue ToolRootKey::Exists => e
        render_error(e.message, status: :conflict, error_code: "ROOT_KEY_EXISTS")
      end

      def rotate
        key, ended = ToolRootKey.rotate!(soul: params[:soul], digest: params[:digest], by: current_agent_session.soul)
        Rails.logger.info("[tool-session] root key rotated for #{key.soul} by #{current_agent_session.soul}; " \
                          "#{ended} session(s) revoked")
        render_data(key.summary.merge("revoked_sessions" => ended))
      end

      private

      def admin_session_hint
        "bin/tool-root-key presents the admin login this harness session holds (bin/agent-activity heartbeat steffon)"
      end
    end
  end
end
