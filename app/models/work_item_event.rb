# One step in a WorkItem's life. `actor` is a worker, a schedule, an app or a
# soul; `detail` holds codes, counts and times, never record text.
class WorkItemEvent < ApplicationRecord
  KINDS = %w[queued claimed lease_renewed lease_expired released completed skipped dead requeued dropped].freeze

  belongs_to :work_item

  validates :kind, inclusion: { in: KINDS }

  def as_api_json
    slice(:id, :kind, :actor, :detail, :created_at).as_json
  end
end
