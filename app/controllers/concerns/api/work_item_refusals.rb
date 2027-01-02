module Api
  # A write to the work queue under rescue_and_log, with the queue's own refusals
  # answered as 409 (the claim is over) or 422 and kept out of the error log.
  #
  # It also keeps an item's `pointer` and `revision` out of the request log. The
  # queue refuses a caller that sends a customer's words there, and the log line is
  # written before it can. Scoped to these controllers, because a global filter
  # would also mask WorkItem#inspect, which an operator reads.
  module WorkItemRefusals
    UNLOGGED = ActiveSupport::ParameterFilter.new([ /(\A|\.)(pointer|revision)\z/ ])

    private

    # Before Rails logs the request, and before it copies a flat body under the
    # wrapper key. Any JSON type is masked.
    def process_action(*)
      request.filtered_parameters.merge!(UNLOGGED.filter(request.filtered_parameters))
      super
    end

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
