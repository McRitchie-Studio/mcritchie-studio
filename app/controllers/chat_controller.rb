# GET /chat: the hub's chat page. The chat itself is the engine's agent chat
# (HubAgentChatsController). The old session-only POST /chat widget, which called
# a model directly, was removed (task hub-pipeline-loose-ends).
class ChatController < ApplicationController
  def index
  end
end
