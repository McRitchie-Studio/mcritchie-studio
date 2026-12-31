# frozen_string_literal: true

# Guard: every third-party action a workflow runs is pinned by commit SHA. A tag (`@v4`) or a
# branch (`@main`) moves when its owner, or whoever takes the owner's account, moves it, and the
# next run executes the new code with this repo's token and secrets. A 40-hex SHA cannot move.
#
# The rule, per `uses:` line under .github:
#   - `./path` (this repo's own file): allowed, it is the tree under review.
#   - `McRitchie-Studio/<repo>/...@main` (a same-org reusable workflow): allowed at `main` or a
#     SHA. The org's own `main` is the trust boundary already (it holds this file), it moves only
#     by a ship, and a SHA pin would hold every satellite on a stale CI until seven PRs moved it.
#   - `docker://image`: must carry an `@sha256:` digest.
#   - anything else is third-party: `owner/repo[/path]@<40 hex>` plus a `# v1.2.3` comment that
#     names the release the SHA is, so a reader and Dependabot can tell what is pinned.
# To move a pin, resolve the new tag (`git ls-remote --tags https://github.com/<owner>/<repo>`,
# the `^{}` line for an annotated tag) and change the SHA and the comment together.
# History: task lock-repos-and-mail (full audit 2026-12-28, finding A10).
require "minitest/autorun"
require "yaml"

class WorkflowActionPinTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  GLOB = File.join(ROOT, ".github/**/*.{yml,yaml}")
  ORG = "McRitchie-Studio"
  USES_LINE = /^\s*(?:-\s*)?uses:\s*(?<ref>[^\s#]+)\s*(?<comment>#.*)?$/
  SHA_PIN = %r{\A[\w.-]+/[\w.-]+(?:/[^@\s]+)?@\h{40}\z}
  VERSION_COMMENT = /\A#\s*v\d+(?:\.\d+)*/
  ORG_REF = %r{\A#{ORG}/[\w.-]+/[^@\s]+@(?:main|\h{40})\z}i

  # Every `uses:` line in the text that breaks the rule, as "line N: <ref> <why>".
  def unpinned(text)
    text.each_line.with_index(1).filter_map do |line, number|
      next unless (m = line.match(USES_LINE))

      why = verdict(m[:ref].delete(%q("')), m[:comment].to_s)
      "line #{number}: #{m[:ref]} #{why}" if why
    end
  end

  def verdict(ref, comment)
    return nil if ref.start_with?("./")
    return (ref.match?(/@sha256:\h{64}\z/) ? nil : "is a container image with no sha256 digest") if ref.start_with?("docker://")
    return (ref.match?(ORG_REF) ? nil : "is a same-org workflow on neither main nor a SHA") if ref.downcase.start_with?("#{ORG.downcase}/")
    return "is not pinned by a 40-character commit SHA" unless ref.match?(SHA_PIN)

    "has no `# v1.2.3` comment naming the release its SHA is" unless comment.match?(VERSION_COMMENT)
  end

  # The `uses:` values YAML itself sees: the job-level and step-level keys.
  def yaml_uses(text)
    doc = YAML.safe_load(text, aliases: true) || {}
    jobs = (doc["jobs"] || {}).values
    steps = jobs.flat_map { |job| job["steps"] || [] } + (doc.dig("runs", "steps") || [])
    (jobs + steps).filter_map { |node| node["uses"] }
  end

  def files
    paths = Dir[GLOB].sort
    refute_empty paths, "no YAML under .github: this guard is looking in the wrong place"
    paths
  end

  def test_every_third_party_action_is_pinned_by_sha
    offenders = files.flat_map do |path|
      unpinned(File.read(path)).map { |hit| "#{path.delete_prefix("#{ROOT}/")} #{hit}" }
    end
    assert_empty offenders, "pin each action by commit SHA with a `# vX.Y.Z` comment:\n  #{offenders.join("\n  ")}"
  end

  # The line read must see every `uses:` YAML sees, or an odd layout slips past it.
  def test_control_the_line_read_sees_every_uses_key
    total = 0
    files.each do |path|
      text = File.read(path)
      seen = text.each_line.filter_map { |line| line.match(USES_LINE)&.[](:ref)&.delete(%q("')) }
      missed = yaml_uses(text) - seen
      assert_empty missed, "#{File.basename(path)}: the line read misses #{missed.inspect}"
      total += yaml_uses(text).size
    end
    assert_operator total, :>, 20, "found #{total} uses keys: the walk is broken"
  end

  SHA = "3d3c42e5aac5ba805825da76410c181273ba90b1"

  def test_unit_a_sha_pin_with_its_release_comment_is_clean
    assert_empty unpinned("      - uses: actions/checkout@#{SHA} # v7.0.1\n")
    assert_empty unpinned("        uses: actions/cache/restore@#{SHA} # v4 (restore only)\n")
    assert_empty unpinned("    uses: ./.github/workflows/reusable-ci.yml\n")
    assert_empty unpinned("    uses: #{ORG}/mcritchie-studio/.github/workflows/reusable-ci.yml@main\n")
    assert_empty unpinned("      - uses: docker://ghcr.io/owner/tool@sha256:#{'a' * 64}\n")
  end

  def test_unit_a_tag_a_branch_or_a_short_sha_is_caught
    %w[actions/checkout@v7 actions/checkout@v7.0.1 ruby/setup-ruby@v1 owner/tool@main owner/tool@3d3c42e owner/tool].each do |ref|
      hits = unpinned("      - uses: #{ref} # v7.0.1\n")
      assert_equal 1, hits.size, "#{ref} must be caught"
      assert_match(/not pinned by a 40-character commit SHA/, hits.first)
    end
    assert_equal 1, unpinned(%(      - uses: "actions/checkout@v7"\n)).size, "a quoted ref is read too"
    assert_equal 1, unpinned("      - name: x\n        uses: actions/checkout@v7\n").size, "a uses key below the dash is read too"
  end

  def test_unit_a_sha_pin_without_a_release_comment_is_caught
    assert_match(/no `# v1.2.3` comment/, unpinned("      - uses: actions/checkout@#{SHA}\n").first)
    assert_match(/no `# v1.2.3` comment/, unpinned("      - uses: actions/checkout@#{SHA} # latest\n").first)
  end

  def test_unit_a_same_org_workflow_on_a_feature_branch_is_caught
    hits = unpinned("    uses: #{ORG}/mcritchie-studio/.github/workflows/reusable-ci.yml@feat/x\n")
    assert_match(/neither main nor a SHA/, hits.first)
  end

  def test_unit_an_untagged_container_action_is_caught
    assert_match(/no sha256 digest/, unpinned("      - uses: docker://alpine:3\n").first)
  end
end
