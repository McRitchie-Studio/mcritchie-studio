# frozen_string_literal: true

require "minitest/autorun"

# The two GitHub Apps are `mcritchie-agent` and `mcritchie-admin` (renamed from
# `mcritchie-deployer` on 2026-09-26; github.com/apps/mcritchie-deployer is 404).
# On 2026-12-05 a session read the inventory's permission row, which left out
# Administration, and wrongly told Alex McRitchie the agent could not rename or
# create repos. These guards keep the inventory in step with the live apps.
class GithubAppDocsGuardTest < Minitest::Test
  INVENTORY = File.expand_path("../../docs/agents/modules/credential-inventory.md", __dir__)

  def inventory = File.read(INVENTORY)

  def row(item) = inventory.lines.find { |l| l.start_with?("| `#{item}` |") }.to_s

  def test_agent_row_lists_administration
    assert_match(/Administration write/, row("github.mcritchie-agent"))
  end

  def test_admin_row_lists_administration_and_names_the_app
    admin = row("github.mcritchie-admin")
    assert_match(/Administration/, admin)
    assert_match(/GitHub App `mcritchie-admin`/, admin)
  end

  def test_both_rows_say_all_repositories
    assert_match(/All repositories/, row("github.mcritchie-agent"))
    assert_match(/All repositories/, row("github.mcritchie-admin"))
  end

  def test_source_control_tells_agents_how_to_read_grants
    doc = File.read(File.expand_path("../../docs/agents/modules/source-control.md", __dir__))
    assert_match(/All repositories, both apps/, doc)
    assert_match(%r{gh api apps/mcritchie-agent --jq \.permissions}, doc)
  end

  def test_no_app_page_under_the_retired_deployer_name
    refute_match(%r{github\.com/apps/mcritchie-deployer|same for `-deployer`}, inventory)
  end
end
