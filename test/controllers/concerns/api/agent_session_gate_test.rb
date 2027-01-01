require "test_helper"

module Api
  # [unit] Which admin gate each board controller declares
  # (Api::AgentSessionGate). The admin gate takes an admin session and nothing
  # else. The shared token passes it only on the controllers
  # SHARED_TOKEN_ADMIN_DOORS names, each worked by a machine process that holds
  # no login. These cases pin that list, so widening it is a reviewed change.
  class AgentSessionGateTest < ActiveSupport::TestCase
    STRICT = :require_admin_session!
    SHARED = :require_admin_session_or_shared_token!

    setup { Rails.application.eager_load! }

    def controllers_declaring(filter)
      Api::V1::BaseController.descendants.select do |klass|
        klass._process_action_callbacks.any? { |callback| callback.filter == filter }
      end.map(&:controller_path).sort
    end

    test "[unit] the shared token passes the admin gate only on the listed machine doors" do
      assert_equal %w[
        api/v1/agent_domain_sessions api/v1/change_builds api/v1/client_builds
        api/v1/devops_shifts api/v1/release_conductor_claims api/v1/work_items
      ], Api::AgentSessionGate::SHARED_TOKEN_ADMIN_DOORS.keys.sort

      assert_equal Api::AgentSessionGate::SHARED_TOKEN_ADMIN_DOORS.keys.sort, controllers_declaring(SHARED)
    end

    test "[unit] every other admin gate takes an admin session and nothing else" do
      assert_equal %w[
        api/v1/agents api/v1/gate_runs api/v1/release_events api/v1/release_notes api/v1/slug_renames
      ], controllers_declaring(STRICT)
    end

    test "[unit] a controller outside the list cannot declare the shared-token gate" do
      error = assert_raises(ArgumentError) do
        Class.new(Api::V1::BaseController) do
          def self.name = "Api::V1::UnlistedController"
          def self.controller_path = "api/v1/unlisted"

          require_admin_session shared_token: true
        end
      end

      assert_match "SHARED_TOKEN_ADMIN_DOORS", error.message
    end

    test "[unit] no admin gate sits on an action a harness key opens" do
      gated = Api::V1::BaseController.descendants.flat_map do |klass|
        klass.harness_key_actions.select do |action|
          klass._process_action_callbacks.any? do |callback|
            [ STRICT, SHARED ].include?(callback.filter) && callback_applies?(klass, callback, action)
          end
        end.map { |action| "#{klass.controller_path}##{action}" }
      end

      assert_empty gated, "a harness key carries no session, so an admin gate would refuse its own door"
    end

    private

    # Whether a before_action runs for `action`, read from its only/except
    # conditions (ActionFilter objects); a callable condition is taken to apply.
    def callback_applies?(klass, callback, action)
      controller = klass.new
      controller.action_name = action
      ifs = callback.instance_variable_get(:@if).grep(AbstractController::Callbacks::ActionFilter)
      unlesses = callback.instance_variable_get(:@unless).grep(AbstractController::Callbacks::ActionFilter)
      ifs.all? { |filter| filter.match?(controller) } && unlesses.none? { |filter| filter.match?(controller) }
    end
  end
end
