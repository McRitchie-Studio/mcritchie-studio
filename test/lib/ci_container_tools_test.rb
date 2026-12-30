# frozen_string_literal: true

# Guard: A STEP IN A CONTAINER JOB CALLS ONLY A CLI THE IMAGE HAS.
#
# A hosted runner's VM carries dozens of CLIs (gh, az, aws, docker, yq, ...). A job
# that runs in the lane image (.github/ci-image/Dockerfile) has only what the
# image installs. ui-budget.yml moved into the image on 2026-11-06 and its two
# alert steps kept calling `gh`: every night after that died on `gh: not found`
# (exit 127), and the alert issue it was meant to feed went silent for eight weeks.
#
# THE IMAGE'S TOOL LIST is the Dockerfile's own self-check, the `for bin in ...`
# line the weekly build runs on itself: a name there is a binary the image is
# proven to hold. A step that calls a hosted-runner CLI (HOSTED_RUNNER_CLIS) not
# on that line fails here. What a setup action installs in the job (Ruby, Node)
# is not a hosted-runner CLI and is not judged.
require "minitest/autorun"
require "yaml"

class CiContainerToolsTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  WORKFLOWS = Dir[File.join(ROOT, ".github/workflows/*.yml")].sort
  DOCKERFILE = File.join(ROOT, ".github/ci-image/Dockerfile")

  # CLIs a GitHub-hosted ubuntu-24.04 runner has on PATH that a bare image does
  # not get for free. Not every one: the ones a workflow step plausibly reaches for.
  HOSTED_RUNNER_CLIS = %w[
    gh az aws gcloud gsutil docker docker-compose podman kubectl helm terraform ansible heroku
    jq yq curl wget zip unzip rsync sudo ssh scp git-lfs
    psql pg_dump mysql sqlite3 redis-cli mongosh
    java mvn gradle go cargo rustc php composer dotnet pwsh swift
    pip pip3 pipx python python3 conda
    convert ffmpeg ffprobe rsvg-convert cmake clang
  ].freeze

  # Where a shell runs a command: the start of a line, after a separator or an
  # opening `$(`, or after a word that takes a command. Leading `NAME=value` words
  # are skipped.
  COMMAND_POSITION = /(?:\A|[\n;|&(`]|\$\(|\b(?:if|while|until|then|do|else|exec|xargs|time|command -v)[ \t])[ \t]*(?:![ \t]+)?(?:[A-Za-z_]\w*=\S*[ \t]+)*/.freeze

  # The hosted-runner CLIs a `run:` script calls. Comment lines are not commands.
  def self.called(run)
    script = run.to_s.lines.reject { |line| line.lstrip.start_with?("#") }.join.gsub(/\\\n\s*/, " ")
    HOSTED_RUNNER_CLIS.select { |cli| script.match?(/#{COMMAND_POSITION.source}#{Regexp.escape(cli)}(?=[ \t\n)]|\z)/) }
  end

  def image_tools
    File.read(DOCKERFILE)[/^RUN for bin in (.*?);/, 1].to_s.split
  end

  def container_steps
    WORKFLOWS.flat_map do |path|
      jobs = (YAML.load_file(path, aliases: true) || {})["jobs"] || {}
      jobs.select { |_, job| job["container"] }.flat_map do |name, job|
        Array(job["steps"]).select { |step| step["run"] }
                           .map { |step| ["#{File.basename(path)} #{name}: #{step['name']}", step["run"]] }
      end
    end
  end

  def test_the_image_states_its_tool_list
    tools = image_tools

    assert_operator tools.size, :>=, 10, "the Dockerfile's `for bin in ...; do` self-check is the image's tool list"
    %w[curl jq git ruby node].each { |tool| assert_includes tools, tool }
    refute_includes tools, "gh", "the lane image has no GitHub CLI; a step posts through the REST API with curl"
  end

  def test_no_container_step_calls_a_cli_the_image_lacks
    steps = container_steps
    refute_empty steps
    tools = image_tools
    offenders = steps.flat_map do |where, run|
      (self.class.called(run) - tools).map { |cli| "#{where} calls `#{cli}`" }
    end

    assert_empty offenders, "these steps run in the lane image, which does not have the CLI. Use what the image has " \
                            "(for GitHub: curl, jq and the job's GITHUB_TOKEN), or add the package to " \
                            ".github/ci-image/Dockerfile and its name to the `for bin in` self-check"
  end

  def test_the_ui_budget_alert_posts_through_the_rest_api
    alert, close = container_steps.select { |where, _| where.start_with?("ui-budget.yml") }.last(2).map(&:last)

    [alert, close].each do |run|
      assert_includes self.class.called(run), "curl"
      assert_includes run, "$GITHUB_API_URL"
      assert_includes run, "set -o pipefail", "a failed search must fail the step, not open a second issue"
    end
    assert_includes alert, '-X POST "$api/issues"'
    assert_includes close, '-X PATCH "$api/issues/$n"'
  end

  # ---- the detector bites -------------------------------------------------------

  def test_the_detector_sees_the_step_that_failed_for_eight_weeks
    old = <<~SH
      prefix="UI budget over:"
      existing=$(gh issue list --state open --search "\\"$prefix\\" in:title" --json number,title \\
        --jq "[.[] | select(.title | startswith(\\"$prefix\\"))][0].number // empty")
      if [ -n "$existing" ]; then
        gh issue comment "$existing" --body "$body"
      fi
    SH

    assert_equal %w[gh], self.class.called(old)
  end

  def test_the_detector_reads_command_position_not_prose
    assert_equal %w[gh], self.class.called("for n in $(gh issue list); do\n  echo $n\ndone")
    assert_equal %w[jq curl], self.class.called("FOO=1 curl -fsS https://x | jq -r .a")
    assert_equal %w[docker], self.class.called("if ! docker ps; then exit 1; fi")
    assert_empty self.class.called("echo \"run gh auth login, then docker\"")
    assert_empty self.class.called("# gh issue list\nbin/ui-budget --collect")
    assert_empty self.class.called("bin/gh-token agent")
    assert_empty self.class.called("npm ci && npx playwright install chromium")
  end
end
