module Api
  # The tier and scope rules an agent session carries onto the board API
  # (docs/agents/system/agent-sessions-design.md, section 5).
  #
  # A request authenticated with the shared secret's token carries no session. It
  # passes the task gate unchanged: that token stays accepted for one release, and
  # BaseController logs each use as legacy. A request with a session is held to its
  # tier and its scope, and its soul is the actor:
  #
  #   require_task_scope    a task write: a studio session scoped to that task, or admin
  #   require_admin_session an admin-tier write (release events and notes, agent
  #                         updates, slug renames): an admin session, and nothing
  #                         else. A request with no session answers 403.
  #
  # The admin gate refuses the shared token unless the controller names it:
  #
  #   require_admin_session shared_token: true
  #                         a door a machine process works (the dispatcher, the
  #                         client-build launcher, a release run's claim, a shift
  #                         lease). Those processes hold the shared token and no
  #                         login, so the token still passes there, and a session
  #                         must still be admin. Each such door is listed in
  #                         SHARED_TOKEN_ADMIN_DOORS, which a test pins, so a new
  #                         one is a reviewed change. The list shrinks as each
  #                         caller takes a login (agent-sessions-design.md, section 8).
  #
  #   require_admin_session_only  an act that must name an admin and that no
  #                               installed hook or sibling app performs (a TikTok
  #                               draft on the operator's phone, a ship_authorized
  #                               release event): an admin session,
  #                               and nothing else. The shared token sits in every
  #                               agent shell, so passing it would gate nothing.
  #                               A controller may say how to get the session in
  #                               admin_session_hint.
  #
  # Every board write that records an actor takes it from session_actor: tasks,
  # task and review events, gate runs, release events, desk records, activities and
  # agent activities. Agent actions record a lane, not a soul, and pin it to `agent`.
  #
  # A session's stage transitions are checked where the stage is written
  # (Api::V1::TasksController#require_transition_tier!).
  #
  # Every refusal answers 403 with the reason.
  module AgentSessionGate
    extend ActiveSupport::Concern

    # The controllers whose admin gate still takes the shared token, and the
    # machine process that presents it there. `require_admin_session
    # shared_token: true` raises at load for a controller this does not name.
    SHARED_TOKEN_ADMIN_DOORS = {
      "api/v1/agent_domain_sessions" => "bin/dispatcher (every holder verb also needs the lease key)",
      "api/v1/change_builds" => "bin/client-build-launcher",
      "api/v1/client_builds" => "bin/client-build-launcher",
      "api/v1/devops_shifts" => "bin/devops-shift (a lane lease)",
      "api/v1/release_conductor_claims" => "bin/release (the run's claim; reassign also needs the operator secret)",
      "api/v1/work_items" => "bin/dispatcher (every holder verb also needs the claim token)"
    }.freeze

    class_methods do
      def require_task_scope(**options)
        before_action :require_task_scope!, **options
      end

      def require_admin_session(shared_token: false, **options)
        return before_action(:require_admin_session!, **options) unless shared_token

        unless SHARED_TOKEN_ADMIN_DOORS.key?(controller_path)
          raise ArgumentError, "#{name} is not in Api::AgentSessionGate::SHARED_TOKEN_ADMIN_DOORS; " \
                               "an admin gate takes the shared token only where that list names it"
        end
        before_action :require_admin_session_or_shared_token!, **options
      end

      def require_admin_session_only(**options)
        before_action :require_admin_session_only!, **options
      end
    end

    private

    def current_agent_session
      Current.agent_session
    end

    # The actor a board write records: the session's soul when a session is
    # present (the param is ignored), else the param as sent.
    def session_actor(param_value)
      current_agent_session ? current_agent_session.soul : param_value.presence
    end

    # The task the request writes. Controllers whose route names it some other way
    # override this.
    def gated_task_slug
      params[:slug].to_s
    end

    def require_task_scope!
      session = current_agent_session
      return if session.nil? || session.covers_task?(gated_task_slug)

      reason = if session.studio?
                 "agent session #{session.slug} is scoped to #{session.task_slug}, not #{gated_task_slug}"
               else
                 "a #{session.tier} session cannot write a task"
               end
      render_session_refusal(reason)
    end

    # An admin session, and nothing else: a request with no session (the shared
    # token) answers 403.
    def require_admin_session!
      session = current_agent_session
      return if session&.admin?

      render_session_refusal("this endpoint needs an admin session; #{admin_refusal_holder(session)}")
    end

    # The admin gate of a SHARED_TOKEN_ADMIN_DOORS controller: an admin session,
    # or the shared token. Any other session answers 403.
    def require_admin_session_or_shared_token!
      session = current_agent_session
      return if session.nil? || session.admin?

      render_session_refusal("this endpoint needs an admin session; #{admin_refusal_holder(session)}")
    end

    def require_admin_session_only!
      session = current_agent_session
      return if session&.admin?

      render_session_refusal([ "this endpoint needs an admin session; #{admin_refusal_holder(session)}",
                               admin_session_hint.presence ].compact.join(". "))
    end

    def admin_refusal_holder(session)
      session ? "#{session.soul} holds a #{session.tier} session" : "the shared token carries no session"
    end

    # How a caller gets the admin session this endpoint needs, as one sentence
    # for the refusal. Controllers override it.
    def admin_session_hint
      nil
    end

    def render_session_refusal(reason)
      render json: { error: reason, error_code: "SESSION_FORBIDDEN" }, status: :forbidden
    end
  end
end
