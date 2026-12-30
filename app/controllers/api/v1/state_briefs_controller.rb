module Api
  module V1
    # GET /api/v1/state_brief: what is in flight right now (Devops::StateBrief),
    # for the SessionStart hook's state brief (bin/lib/state_brief.rb). One small
    # read-only answer, so a session starts knowing the tasks in `building` and
    # `submitted`, the current release and anything red. Bearer-gated like the
    # insight feed beside it, and a harness key may read it.
    class StateBriefsController < BaseController
      accepts_harness_key :show

      def show
        render_data(Devops::StateBrief.call)
      end
    end
  end
end
