require "test_helper"
require Rails.root.join("db/migrate/20261231210000_link_owner_teams_identity.rb").to_s

# [unit] LinkOwnerTeamsIdentity links Alex McRitchie's Entra object id (the
# Commercial Welding tenant) to the owner's person, once, and never takes an
# identity that already belongs to someone else.
class LinkOwnerTeamsIdentityMigrationTest < ActiveSupport::TestCase
  M = LinkOwnerTeamsIdentity

  setup do
    AgentPersonIdentity.where(platform: "teams", external_id: M::OWNER_AAD_OBJECT_ID).delete_all
    @owner = AgentPerson.resolve!(platform: "discord", external_id: M::OWNER_DISCORD_ID, display_name: "Alex McRitchie")
  end

  # What the migration said, whatever another test left Migration.verbose at.
  def migrate(direction)
    verbose_was = ActiveRecord::Migration.verbose
    ActiveRecord::Migration.verbose = true
    capture_io { M.new.public_send(direction) }.join
  ensure
    ActiveRecord::Migration.verbose = verbose_was
  end

  def teams_identities = AgentPersonIdentity.where(platform: "teams", external_id: M::OWNER_AAD_OBJECT_ID)

  test "[unit] the migration's ids are the ones config/agent_routes.yml and AgentPerson::OWNER carry" do
    yaml = YAML.safe_load_file(AgentMessages::ChannelRoutes::PATH, aliases: false)

    assert_equal yaml.dig("teams", "owner_aad_object_id"), M::OWNER_AAD_OBJECT_ID
    assert_equal AgentPerson::OWNER[:external_id], M::OWNER_DISCORD_ID
  end

  test "[unit] up links the owner's Entra object id to the owner person; a second run adds nothing; down removes it" do
    migrate(:up)
    identity = teams_identities.sole
    assert_equal [ @owner.id, "Alex McRitchie" ], [ identity.agent_person_id, identity.display_name ]
    assert_equal @owner, AgentPerson.resolve!(platform: "teams", external_id: M::OWNER_AAD_OBJECT_ID, display_name: "Alex")

    assert_no_difference -> { AgentPersonIdentity.count } do
      migrate(:up)
    end

    migrate(:down)
    assert_empty teams_identities
    assert AgentPerson.exists?(@owner.id), "down never removes the person"
  end

  test "[unit] up after AgentPerson.seed_owner! (which links the same id from the config) adds nothing" do
    AgentMessages::TeamsRoutes.reset!
    AgentPerson.seed_owner!
    assert_equal @owner.id, teams_identities.sole.agent_person_id

    assert_no_difference -> { AgentPersonIdentity.count } do
      migrate(:up)
    end
  end

  test "[unit] an Entra id that already belongs to another person is left alone, said so, and down does not touch it" do
    other = AgentPerson.resolve!(platform: "teams", external_id: M::OWNER_AAD_OBJECT_ID, display_name: "Someone")
    refute_equal @owner.id, other.id

    output = migrate(:up)

    assert_equal other.id, teams_identities.sole.agent_person_id
    assert_includes output, "already belongs to person #{other.id}"
    migrate(:down)
    assert_equal other.id, teams_identities.sole.agent_person_id
  end

  test "[unit] with no owner person the migration does nothing" do
    AgentPersonIdentity.where(platform: "discord", external_id: M::OWNER_DISCORD_ID).delete_all

    output = migrate(:up)

    assert_empty teams_identities
    assert_includes output, "no owner person"
  end
end
