# frozen_string_literal: true

module Devops
  # What is in flight right now, as the few facts a terminal session wants at its
  # start: the tasks in `building` and `submitted` with their souls, the current
  # release, and anything red. GET /api/v1/state_brief serves it;
  # bin/lib/state_brief.rb (the SessionStart hook's half) prints it.
  #
  # Read-only, and bounded: two task queries (the newest PER_STAGE rows of each
  # stage, and the counts), one release read, one gate read. The hook waits two
  # seconds at most, so nothing here walks a table.
  class StateBrief
    STAGES = %w[building submitted].freeze
    PER_STAGE = 12
    RED_LIMIT = 8

    def self.call = new.to_h

    def to_h
      { "tasks" => tasks, "counts" => counts, "release" => release, "red" => red }
    end

    private

    def tasks
      STAGES.flat_map do |stage|
        Task.where(stage: stage).order(updated_at: :desc).limit(PER_STAGE).map { |task| task_row(task) }
      end
    end

    def task_row(task)
      row = { "slug" => task.slug, "stage" => task.stage, "soul" => soul(task) }
      if task.stage == "building" && task.blocked_at.present?
        row["blocked"] = true
        row["block_kind"] = task.block_kind
      end
      row["approval"] = "waiting" if task.approval_status == "waiting"
      row.compact
    end

    # The assignee, else the soul the build was stamped with.
    def soul(task)
      task.agent_slug.presence || task.devops["built_by"].presence
    end

    def counts
      found = Task.where(stage: STAGES).group(:stage).count
      STAGES.index_with { |stage| found[stage].to_i }
    end

    def current_release
      return @current_release if defined?(@current_release)

      @current_release = Release.current
    end

    def release
      rel = current_release
      return nil unless rel

      { "slug" => rel.slug, "state" => rel.state, "stage" => rel.current_stage&.to_s,
        "tasks" => Task.where(release_slug: rel.slug).count }.compact
    end

    # Red, newest concern first: a gate of the current release whose newest
    # attempt failed, then every blocked building task (the task list above shows
    # only the newest rows of a stage).
    def red
      (release_gate_lines + blocked_lines).first(RED_LIMIT)
    end

    def release_gate_lines
      rel = current_release
      return [] unless rel

      GateRun.latest_by_key(subject_type: "release", subject_slug: rel.slug).filter_map do |key, run|
        "release #{rel.slug}: gate #{key} failed (attempt #{run.attempt})" if run.success == false
      end
    end

    def blocked_lines
      Task.blocked.order(blocked_at: :desc).limit(RED_LIMIT).map do |task|
        "task #{task.slug} blocked#{" (#{task.block_kind})" if task.block_kind.present?}"
      end
    end
  end
end
