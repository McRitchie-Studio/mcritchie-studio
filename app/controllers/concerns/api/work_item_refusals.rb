module Api
  # A write to the work queue under rescue_and_log, with the queue's own refusals
  # answered as 409 (the claim is over) or 422 and kept out of the error log.
  module WorkItemRefusals
    private

    def guarded(target: nil)
      refusal = nil
      value = rescue_and_log(target: target) do
        yield
      rescue WorkItem::Refused => e
        refusal = e
        nil
      end
      if refusal
        render_error(refusal.message, error_code: refusal.code,
                                      status: refusal.code == "NOT_HOLDER" ? :conflict : :unprocessable_entity)
      end
      value
    end

    # 201 for a new item, 200 for one that was already queued.
    def render_enqueued(outcome)
      render_data(outcome.item.as_api_json, status: outcome.created ? :created : :ok, meta: { created: outcome.created })
    end
  end
end
