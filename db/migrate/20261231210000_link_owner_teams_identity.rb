# Teams (docs/agents/system/agent-message-loop.md, "Teams"): Alex McRitchie's
# Entra user in the Commercial Welding Microsoft 365 tenant becomes a `teams`
# identity of the owner's person (found by his Discord id, as
# LinkOwnerSlackIdentity found it), so his Teams messages are answered as the
# owner instead of held. The id is config/agent_routes.yml
# teams.owner_aad_object_id (an activity's from.aadObjectId), copied here so the
# migration stands alone. Idempotent; never moves an identity that already
# belongs to someone (it says so when it finds one on another person).
# AgentPerson.seed_owner! does the same from the config, but does not reach
# production.
class LinkOwnerTeamsIdentity < ActiveRecord::Migration[8.1]
  OWNER_DISCORD_ID = "536552944271753216"
  OWNER_AAD_OBJECT_ID = "70e306f9-1ec9-4588-a9e7-db2dda46cde9"

  class Identity < ActiveRecord::Base
    self.table_name = "agent_person_identities"
  end

  def up
    owner = Identity.find_by(platform: "discord", external_id: OWNER_DISCORD_ID)
    unless owner
      say "no owner person (no discord identity #{OWNER_DISCORD_ID}); nothing linked"
      return
    end

    held = Identity.find_by(platform: "teams", external_id: OWNER_AAD_OBJECT_ID)
    if held
      unless held.agent_person_id == owner.agent_person_id
        say "the owner's Entra object id already belongs to person #{held.agent_person_id}; left alone " \
            "(move it with bin/rails agent_people:link PERSON=#{owner.agent_person_id} PLATFORM=teams EXTERNAL_ID=… REASSIGN=1)"
      end
      return
    end

    now = Time.current
    Identity.create!(agent_person_id: owner.agent_person_id, platform: "teams", external_id: OWNER_AAD_OBJECT_ID,
                     display_name: "Alex McRitchie", created_at: now, updated_at: now)
  end

  def down
    owner = Identity.find_by(platform: "discord", external_id: OWNER_DISCORD_ID)
    return unless owner

    Identity.where(platform: "teams", external_id: OWNER_AAD_OBJECT_ID, agent_person_id: owner.agent_person_id).delete_all
  end
end
