require "test_helper"

# The hub is a PUBLIC repo. The cleanup audit of 2026-11-28 found deal terms (an
# acquisition prototype bundle), owner money figures, a child's health-record design,
# a retired cloud account id and old audits in its tree. They now live in the private
# agent tree (.agents/epics/). This guard keeps them out: audits and retros are written
# there (Release::Retro.private_dir), and these paths and strings never come back.
class PublicRepoPrivacyTest < ActiveSupport::TestCase
  FORBIDDEN_PATHS = %w[
    docs/agents/audits
    docs/agents/archive/prototypes
    docs/agents/system/mychart-connection-design.md
    docs/agents/system/turf-vault-audit-rfp.md
    docs/agents/system/ecosystem-audit-2026-05-17.md
  ].freeze

  test "[unit] private records never sit in the public hub tree" do
    present = FORBIDDEN_PATHS.select { |rel| Rails.root.join(rel).exist? }
    assert_empty present, "move these to /Users/alex/projects/.agents/epics/ (private): #{present.join(', ')}"
  end

  test "[unit] no git bundle is tracked anywhere in the hub" do
    bundles = `git -C #{Rails.root} ls-files -- '*.bundle'`.split("\n")
    assert_empty bundles, "a git bundle carries a whole repo's history into this public tree: #{bundles.join(', ')}"
  end
end
