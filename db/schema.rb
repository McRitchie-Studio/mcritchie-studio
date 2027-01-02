# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_31_234500) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "action_grades", force: :cascade do |t|
    t.bigint "agent_action_id"
    t.bigint "agent_activity_id"
    t.boolean "banked", default: false, null: false
    t.datetime "created_at", null: false
    t.boolean "discarded", default: false, null: false
    t.string "disposition", null: false
    t.string "grader", null: false
    t.text "long_form"
    t.string "slug", null: false
    t.string "source_activity_slug"
    t.datetime "updated_at", null: false
    t.index ["agent_action_id", "grader"], name: "index_action_grades_on_agent_action_id_and_grader", unique: true
    t.index ["agent_action_id"], name: "index_action_grades_on_agent_action_id"
    t.index ["agent_activity_id", "grader"], name: "index_action_grades_on_agent_activity_id_and_grader", unique: true, where: "(agent_activity_id IS NOT NULL)"
    t.index ["agent_activity_id"], name: "index_action_grades_on_agent_activity_id"
    t.index ["banked"], name: "index_action_grades_on_banked"
    t.index ["source_activity_slug"], name: "index_action_grades_on_source_activity_slug", unique: true, where: "(source_activity_slug IS NOT NULL)"
  end

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "activities", force: :cascade do |t|
    t.string "activity_type"
    t.string "agent_slug"
    t.datetime "created_at", null: false
    t.text "description"
    t.jsonb "metadata", default: {}
    t.string "slug"
    t.string "task_slug"
    t.datetime "updated_at", null: false
    t.index ["activity_type", "created_at"], name: "index_activities_on_activity_type_and_created_at"
    t.index ["activity_type"], name: "index_activities_on_activity_type"
    t.index ["agent_slug"], name: "index_activities_on_agent_slug"
    t.index ["slug"], name: "index_activities_on_slug", unique: true
    t.index ["task_slug"], name: "index_activities_on_task_slug"
  end

  create_table "agent_actions", force: :cascade do |t|
    t.string "actor", default: "agent", null: false
    t.bigint "agent_activity_id"
    t.bigint "cache_read_tokens", default: 0
    t.decimal "cost", precision: 10, scale: 4, default: "0.0"
    t.datetime "created_at", null: false
    t.integer "duration_ms"
    t.string "event_slug"
    t.boolean "feedback_anchor", default: false, null: false
    t.string "idempotency_key"
    t.text "input"
    t.text "key_method"
    t.string "key_method_lang"
    t.string "kind", null: false
    t.string "mascot"
    t.string "model"
    t.datetime "occurred_at", null: false
    t.string "outcome", default: "pending", null: false
    t.text "output"
    t.string "result_slug"
    t.integer "seq", default: 0, null: false
    t.string "session_id", null: false
    t.string "source_turn_uuid"
    t.string "stage"
    t.string "summary"
    t.string "task_slug"
    t.bigint "tokens_in", default: 0, null: false
    t.bigint "tokens_out", default: 0, null: false
    t.datetime "updated_at", null: false
    t.index ["agent_activity_id"], name: "index_agent_actions_on_agent_activity_id"
    t.index ["event_slug", "occurred_at"], name: "index_agent_actions_on_dream_fired", where: "((kind)::text = 'dream_fired'::text)"
    t.index ["feedback_anchor"], name: "index_agent_actions_on_feedback_anchor"
    t.index ["idempotency_key"], name: "index_agent_actions_on_idempotency_key", unique: true, where: "(idempotency_key IS NOT NULL)"
    t.index ["occurred_at"], name: "index_agent_actions_on_occurred_at"
    t.index ["session_id", "seq"], name: "index_agent_actions_on_session_id_and_seq"
    t.index ["source_turn_uuid"], name: "index_agent_actions_on_source_turn_uuid"
    t.index ["task_slug", "seq"], name: "index_agent_actions_on_task_slug_and_seq"
  end

  create_table "agent_activities", force: :cascade do |t|
    t.string "agent"
    t.bigint "cache_creation_tokens"
    t.bigint "cache_read_tokens"
    t.string "category", null: false
    t.datetime "closed_at"
    t.decimal "cost", precision: 10, scale: 4
    t.datetime "created_at", null: false
    t.text "key_method"
    t.string "key_method_lang"
    t.string "mascot"
    t.string "model"
    t.datetime "opened_at", null: false
    t.string "outcome_slug"
    t.bigint "parent_span_id"
    t.string "reason_slug", null: false
    t.integer "seq", default: 0, null: false
    t.string "session_id", null: false
    t.string "stage"
    t.string "supervisor_agent"
    t.string "task_slug"
    t.bigint "tokens_in"
    t.bigint "tokens_out"
    t.string "transcript_path"
    t.string "turn_uuid"
    t.datetime "updated_at", null: false
    t.index ["model", "opened_at"], name: "index_agent_activities_on_model_and_opened_at"
    t.index ["opened_at"], name: "index_agent_activities_on_opened_at"
    t.index ["parent_span_id"], name: "index_agent_activities_on_parent_span_id"
    t.index ["session_id", "closed_at"], name: "index_agent_activities_on_session_id_and_closed_at"
    t.index ["session_id", "seq"], name: "index_agent_activities_on_session_id_and_seq"
    t.index ["session_id", "transcript_path"], name: "index_agent_activities_on_session_and_transcript"
    t.index ["session_id", "turn_uuid"], name: "index_agent_activities_on_session_and_turn", unique: true, where: "(turn_uuid IS NOT NULL)"
    t.index ["task_slug", "seq"], name: "index_agent_activities_on_task_slug_and_seq"
  end

  create_table "agent_dispatchers", force: :cascade do |t|
    t.string "worker_id", null: false
    t.string "host"
    t.jsonb "souls", default: [], null: false
    t.integer "running", default: 0, null: false
    t.integer "capacity"
    t.datetime "paused_until"
    t.string "pause_reason"
    t.string "state"
    t.string "version"
    t.datetime "started_at"
    t.datetime "last_seen_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "role", default: "primary", null: false
    t.jsonb "standby_domains", default: [], null: false
    t.boolean "op_ok"
    t.boolean "gh_ok"
    t.string "power_source"
    t.datetime "harness_checked_at"
    t.integer "harness_failing_beats", default: 0, null: false
    t.index ["last_seen_at"], name: "index_agent_dispatchers_on_last_seen_at"
    t.index ["worker_id"], name: "index_agent_dispatchers_on_worker_id", unique: true
    t.check_constraint "role::text = ANY (ARRAY['primary'::character varying::text, 'standby'::character varying::text])", name: "agent_dispatchers_role_known"
  end

  create_table "agent_domain_sessions", force: :cascade do |t|
    t.string "domain", null: false
    t.string "holder"
    t.datetime "lease_expires_at"
    t.datetime "heartbeat_at"
    t.string "claude_session_id"
    t.integer "generation", default: 1, null: false
    t.integer "turns", default: 0, null: false
    t.bigint "context_tokens", default: 0, null: false
    t.datetime "checkpointed_at"
    t.integer "checkpoint_bytes"
    t.datetime "handback_requested_at"
    t.string "handback_requested_by"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "lease_key_digest"
    t.string "last_fault"
    t.datetime "last_fault_at"
    t.index ["domain"], name: "index_agent_domain_sessions_on_domain", unique: true
  end

  create_table "agent_domain_summaries", force: :cascade do |t|
    t.string "domain", null: false
    t.integer "generation", null: false
    t.text "text", null: false
    t.string "source_session_id"
    t.integer "turns_covered", default: 0, null: false
    t.bigint "context_tokens"
    t.string "written_by"
    t.datetime "created_at", null: false
    t.index ["domain", "generation"], name: "index_agent_domain_summaries_on_domain_and_generation", unique: true
  end

  create_table "agent_login_requests", force: :cascade do |t|
    t.string "agent_session_slug"
    t.integer "code_attempts", default: 0, null: false
    t.string "collect_digest", null: false
    t.datetime "collected_at"
    t.datetime "created_at", null: false
    t.datetime "decided_at"
    t.string "decided_by"
    t.string "harness_session_id", null: false
    t.string "phrase_digest", null: false
    t.string "refusal_reason"
    t.datetime "requested_at", null: false
    t.string "slug", null: false
    t.string "soul", null: false
    t.string "status", default: "pending", null: false
    t.datetime "updated_at", null: false
    t.string "kind", default: "admin_login", null: false
    t.string "label"
    t.index ["agent_session_slug"], name: "index_agent_login_requests_on_agent_session_slug"
    t.index ["slug"], name: "index_agent_login_requests_on_slug", unique: true
    t.index ["status", "requested_at"], name: "index_agent_login_requests_on_status_and_requested_at"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying::text, 'granted'::character varying::text, 'refused'::character varying::text])", name: "agent_login_requests_status_known"
  end

  create_table "agent_mailbox_incidents", force: :cascade do |t|
    t.string "kind", null: false
    t.jsonb "detail", default: {}, null: false
    t.datetime "opened_at", null: false
    t.datetime "resolved_at"
    t.datetime "alert_posted_at"
    t.datetime "recovery_posted_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "subject"
    t.bigint "episode_id"
    t.datetime "flap_posted_at"
    t.datetime "escalated_at"
    t.datetime "final_recovery_at"
    t.datetime "final_posted_at"
    t.index ["episode_id"], name: "index_agent_mailbox_incidents_on_episode_id"
    t.index ["kind", "subject"], name: "index_agent_mailbox_incidents_one_open_per_subject", unique: true, where: "((resolved_at IS NULL) AND (subject IS NOT NULL))"
    t.index ["kind"], name: "index_agent_mailbox_incidents_one_open_per_kind", unique: true, where: "((resolved_at IS NULL) AND (subject IS NULL))"
    t.check_constraint "kind::text = ANY (ARRAY['dispatcher_silent'::character varying::text, 'message_waiting'::character varying::text, 'db_backup_missing'::character varying::text, 'db_backup_sweep_failed'::character varying::text, 'submitted_unclaimed'::character varying::text, 'change_build_refused'::character varying::text, 'harness_degraded'::character varying::text, 'work_item_dead'::character varying::text])", name: "agent_mailbox_incidents_kind_known"
  end

  create_table "agent_message_cursors", force: :cascade do |t|
    t.string "channel", null: false
    t.string "source_ref", null: false
    t.string "cursor"
    t.datetime "polled_at"
    t.text "last_error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["channel", "source_ref"], name: "index_agent_message_cursors_on_channel_and_source_ref", unique: true
  end

  create_table "agent_message_events", force: :cascade do |t|
    t.bigint "agent_message_id", null: false
    t.string "kind", null: false
    t.string "actor"
    t.jsonb "detail", default: {}, null: false
    t.datetime "created_at", null: false
    t.index ["agent_message_id", "id"], name: "index_agent_message_events_on_agent_message_id_and_id"
    t.index ["agent_message_id"], name: "index_agent_message_events_on_agent_message_id"
    t.index ["kind", "created_at"], name: "index_agent_message_events_on_kind_and_created_at"
  end

  create_table "agent_messages", force: :cascade do |t|
    t.string "channel", null: false
    t.string "external_id", null: false
    t.string "guild_id"
    t.string "channel_ref", null: false
    t.string "thread_key", null: false
    t.string "author_ref"
    t.string "author_name"
    t.text "content", default: "", null: false
    t.jsonb "mentions", default: {}, null: false
    t.string "soul_slug"
    t.string "routed_by"
    t.string "status", default: "received", null: false
    t.string "claimed_by"
    t.datetime "claimed_at"
    t.datetime "lease_expires_at"
    t.integer "attempts", default: 0, null: false
    t.text "response_text"
    t.text "action_summary"
    t.string "reply_nonce"
    t.string "reply_external_id"
    t.string "reply_status"
    t.datetime "reply_posted_at"
    t.datetime "completed_at"
    t.datetime "sent_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "usage_refunds", default: 0, null: false
    t.string "claude_session_id"
    t.string "claude_cwd"
    t.text "reasoning"
    t.jsonb "run_meta", default: {}, null: false
    t.bigint "person_id"
    t.datetime "hold_released_at"
    t.string "hold_released_by"
    t.jsonb "envelope", default: {}, null: false
    t.jsonb "intake_card"
    t.index ["channel", "external_id"], name: "index_agent_messages_on_channel_and_external_id", unique: true
    t.index ["soul_slug", "completed_at"], name: "index_agent_messages_on_soul_and_completed_at"
    t.index ["soul_slug", "person_id", "created_at"], name: "index_agent_messages_on_person_ledger"
    t.index ["soul_slug", "status", "id"], name: "index_agent_messages_on_soul_slug_and_status_and_id"
    t.index ["status"], name: "index_agent_messages_on_status"
    t.index ["thread_key", "id"], name: "index_agent_messages_on_thread_key_and_id"
    t.check_constraint "reply_status::text = ANY (ARRAY['queued'::character varying::text, 'posted'::character varying::text, 'skipped'::character varying::text, 'failed'::character varying::text])", name: "agent_messages_reply_status_known"
    t.check_constraint "status::text = ANY (ARRAY['received'::character varying::text, 'claimed'::character varying::text, 'completed'::character varying::text, 'dead'::character varying::text, 'unrouted'::character varying::text, 'held'::character varying::text])", name: "agent_messages_status_known"
  end

  create_table "agent_people", force: :cascade do |t|
    t.string "display_name", null: false
    t.bigint "user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "role", default: "public", null: false
    t.string "client_domain"
    t.index ["user_id"], name: "index_agent_people_on_user_id", unique: true
    t.check_constraint "role::text = ANY (ARRAY['owner'::character varying::text, 'team'::character varying::text, 'client'::character varying::text, 'public'::character varying::text])", name: "agent_people_role_known"
  end

  create_table "agent_person_identities", force: :cascade do |t|
    t.bigint "agent_person_id", null: false
    t.string "platform", null: false
    t.string "external_id", null: false
    t.string "display_name"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["agent_person_id"], name: "index_agent_person_identities_on_agent_person_id"
    t.index ["platform", "external_id"], name: "index_agent_person_identities_on_platform_and_external_id", unique: true
  end

  create_table "agent_person_notes", force: :cascade do |t|
    t.bigint "agent_person_id", null: false
    t.string "body", null: false
    t.string "fingerprint", null: false
    t.bigint "source_message_id"
    t.string "soul_slug"
    t.datetime "noted_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "domain", default: "", null: false
    t.index ["agent_person_id", "domain", "fingerprint"], name: "index_agent_person_notes_on_person_domain_fingerprint", unique: true
    t.index ["agent_person_id", "noted_at"], name: "index_agent_person_notes_on_agent_person_id_and_noted_at"
  end

  create_table "agent_proposals", force: :cascade do |t|
    t.string "thread_key", null: false
    t.string "channel", null: false
    t.string "guild_id"
    t.string "channel_ref", null: false
    t.string "soul_slug", null: false
    t.bigint "person_id"
    t.bigint "source_message_id"
    t.bigint "confirm_message_id"
    t.string "kind", null: false
    t.string "capability", null: false
    t.jsonb "params", default: {}, null: false
    t.string "summary"
    t.string "status", default: "proposed", null: false
    t.datetime "expires_at", null: false
    t.datetime "settled_at"
    t.string "settled_by"
    t.jsonb "result", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["confirm_message_id"], name: "index_agent_proposals_on_confirm_message_id"
    t.index ["person_id"], name: "index_agent_proposals_on_person_id"
    t.index ["source_message_id"], name: "index_agent_proposals_on_source_message_id"
    t.index ["thread_key", "status"], name: "index_agent_proposals_on_thread_and_status"
    t.check_constraint "kind::text = ANY (ARRAY['ask'::character varying::text, 'operate'::character varying::text, 'change'::character varying::text, 'upgrade'::character varying::text])", name: "agent_proposals_kind_known"
    t.check_constraint "status::text = ANY (ARRAY['proposed'::character varying::text, 'confirmed'::character varying::text, 'rejected'::character varying::text, 'expired'::character varying::text, 'executed'::character varying::text])", name: "agent_proposals_status_known"
  end

  create_table "agent_sessions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "expires_at", null: false
    t.string "harness_session_id"
    t.datetime "issued_at", null: false
    t.string "issued_by", null: false
    t.datetime "revoked_at"
    t.string "revoked_by"
    t.string "slug", null: false
    t.string "soul", null: false
    t.string "task_slug"
    t.string "tier", null: false
    t.datetime "updated_at", null: false
    t.string "label"
    t.string "tool"
    t.string "tool_scope"
    t.string "tool_app"
    t.string "tool_caller"
    t.bigint "tool_root_key_id"
    t.index ["slug"], name: "index_agent_sessions_on_slug", unique: true
    t.index ["soul", "tier"], name: "index_agent_sessions_on_soul_and_tier"
    t.index ["task_slug", "revoked_at"], name: "index_agent_sessions_on_task_slug_and_revoked_at"
    t.index ["tool_root_key_id"], name: "index_agent_sessions_on_tool_root_key_id"
  end

  create_table "agent_setup_steps", force: :cascade do |t|
    t.bigint "agent_setup_id", null: false
    t.string "key", null: false
    t.integer "position", null: false
    t.string "done_by"
    t.datetime "done_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["agent_setup_id", "key"], name: "index_agent_setup_steps_on_agent_setup_id_and_key", unique: true
    t.index ["agent_setup_id"], name: "index_agent_setup_steps_on_agent_setup_id"
  end

  create_table "agent_setups", force: :cascade do |t|
    t.string "agent_slug", null: false
    t.string "kind", null: false
    t.string "target", null: false
    t.string "status", default: "pending", null: false
    t.jsonb "details", default: {}, null: false
    t.text "status_reason"
    t.string "opened_by", null: false
    t.string "submitted_by"
    t.datetime "submitted_at"
    t.string "verified_by"
    t.datetime "verified_at"
    t.datetime "ready_at"
    t.string "closed_by"
    t.datetime "closed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["agent_slug", "kind", "target"], name: "index_agent_setups_one_live_per_target", unique: true, where: "(closed_at IS NULL)"
    t.index ["status"], name: "index_agent_setups_on_status"
    t.check_constraint "kind::text = 'discord_bot'::text", name: "agent_setups_kind_known"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying::text, 'checking'::character varying::text, 'verifying'::character varying::text, 'needs_attention'::character varying::text, 'ready'::character varying::text, 'closed'::character varying::text])", name: "agent_setups_status_known"
  end

  create_table "agents", force: :cascade do |t|
    t.string "agent_type"
    t.string "avatar"
    t.jsonb "config", default: {}
    t.datetime "created_at", null: false
    t.text "description"
    t.datetime "last_active_at"
    t.jsonb "metadata", default: {}
    t.string "name", null: false
    t.integer "position", default: 0
    t.string "slug", null: false
    t.string "status", default: "active"
    t.string "title"
    t.datetime "updated_at", null: false
    t.index ["slug"], name: "index_agents_on_slug", unique: true
    t.index ["status"], name: "index_agents_on_status"
  end

  create_table "alt_video_clip_versions", force: :cascade do |t|
    t.bigint "alt_video_clip_id", null: false
    t.bigint "byte_size", null: false
    t.datetime "created_at", null: false
    t.integer "number", null: false
    t.string "object_key", null: false
    t.string "original_filename"
    t.datetime "primary_since", null: false
    t.datetime "updated_at", null: false
    t.index ["alt_video_clip_id", "number"], name: "index_alt_video_clip_versions_on_alt_video_clip_id_and_number", unique: true
    t.index ["object_key"], name: "index_alt_video_clip_versions_on_object_key", unique: true
  end

  create_table "alt_video_clips", force: :cascade do |t|
    t.string "alt_video_slug", null: false
    t.integer "chunk_ordinal", null: false
    t.datetime "created_at", null: false
    t.integer "end_ms", null: false
    t.string "regenerate_note"
    t.datetime "regenerate_requested_at"
    t.string "slug", null: false
    t.integer "start_ms", null: false
    t.datetime "updated_at", null: false
    t.index ["alt_video_slug", "chunk_ordinal"], name: "index_alt_video_clips_on_alt_video_slug_and_chunk_ordinal", unique: true
    t.index ["slug"], name: "index_alt_video_clips_on_slug", unique: true
  end

  create_table "alt_videos", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "video_slug", null: false
    t.integer "number", null: false
    t.string "slug", null: false
    t.jsonb "swaps", default: [], null: false
    t.datetime "updated_at", null: false
    t.index ["slug"], name: "index_alt_videos_on_slug", unique: true
    t.index ["video_slug", "number"], name: "index_alt_videos_on_video_slug_and_number", unique: true
  end

  create_table "app_credentials", force: :cascade do |t|
    t.string "app_slug", null: false
    t.string "purpose", null: false
    t.string "token_digest", null: false
    t.string "label"
    t.string "issued_by"
    t.datetime "last_used_at"
    t.datetime "revoked_at"
    t.string "revoked_by"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["app_slug", "purpose"], name: "index_app_credentials_one_live_per_app_purpose", unique: true, where: "(revoked_at IS NULL)"
    t.index ["token_digest"], name: "index_app_credentials_on_token_digest", unique: true
    t.check_constraint "purpose::text = ANY (ARRAY['agent-chat'::character varying::text, 'qbo-read'::character varying::text, 'qbo-invoice'::character varying::text])", name: "app_credentials_purpose_known"
  end

  create_table "app_ctos", force: :cascade do |t|
    t.string "app_slug", null: false
    t.string "name", null: false
    t.string "portrait"
    t.jsonb "palette", default: {}, null: false
    t.text "plan"
    t.jsonb "facts", default: {}, null: false
    t.string "app_request_token"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "launch_animation_pending", default: false, null: false
    t.index ["app_slug"], name: "index_app_ctos_on_app_slug", unique: true
  end

  create_table "app_memberships", force: :cascade do |t|
    t.string "app_slug", null: false
    t.string "user_slug", null: false
    t.string "role", default: "owner", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["app_slug", "user_slug"], name: "index_app_memberships_on_app_slug_and_user_slug", unique: true
    t.index ["user_slug"], name: "index_app_memberships_on_user_slug"
    t.check_constraint "role::text = 'owner'::text", name: "app_memberships_role_known"
  end

  create_table "app_preview_versions", force: :cascade do |t|
    t.string "app_slug", null: false
    t.string "version", null: false
    t.string "published_by"
    t.integer "file_count", null: false
    t.integer "byte_size", null: false
    t.jsonb "manifest", default: {}, null: false
    t.datetime "published_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["app_slug", "published_at"], name: "index_app_preview_versions_on_app_slug_and_published_at"
    t.index ["app_slug", "version"], name: "index_app_preview_versions_on_app_slug_and_version", unique: true
  end

  create_table "app_requests", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "discord_notified_at"
    t.text "prompt", null: false
    t.datetime "queued_at"
    t.boolean "showcase", default: false, null: false
    t.string "status", default: "draft", null: false
    t.string "subdomain"
    t.string "task_slug"
    t.string "tier", default: "vibe", null: false
    t.string "token", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.string "cto_name"
    t.string "cto_avatar"
    t.jsonb "palette", default: {}, null: false
    t.jsonb "answers", default: {}, null: false
    t.string "origin"
    t.index ["status"], name: "index_app_requests_on_status"
    t.index ["subdomain"], name: "index_app_requests_on_holding_subdomain", unique: true, where: "((subdomain IS NOT NULL) AND ((status)::text = ANY (ARRAY[('queued'::character varying)::text, ('building'::character varying)::text, ('live'::character varying)::text])))"
    t.index ["token"], name: "index_app_requests_on_token", unique: true
    t.index ["user_id"], name: "index_app_requests_on_user_id"
    t.check_constraint "status::text = ANY (ARRAY['draft'::character varying::text, 'queued'::character varying::text, 'building'::character varying::text, 'live'::character varying::text, 'cancelled'::character varying::text])", name: "app_requests_status_known"
  end

  create_table "appearance_reference_photos", force: :cascade do |t|
    t.string "appearance_slug", null: false
    t.boolean "chosen", default: false, null: false
    t.datetime "created_at", null: false
    t.float "face_fill"
    t.float "face_score"
    t.integer "face_subjects"
    t.datetime "found_at"
    t.integer "height"
    t.text "image_url", null: false
    t.string "mime_type"
    t.string "operator_verdict"
    t.datetime "operator_verdict_at"
    t.text "page_url"
    t.integer "position"
    t.text "query"
    t.string "rejection_reason"
    t.string "slug", null: false
    t.string "source", null: false
    t.text "thumb_url"
    t.text "title"
    t.datetime "updated_at", null: false
    t.integer "width"
    t.index ["appearance_slug", "chosen"], name: "index_reference_photos_per_look"
    t.index ["appearance_slug", "image_url"], name: "index_reference_photos_unique_per_look", unique: true
    t.index ["appearance_slug", "operator_verdict"], name: "index_reference_photos_verdict_per_look"
    t.index ["slug"], name: "index_appearance_reference_photos_on_slug", unique: true
  end

  create_table "appearance_uniform_photos", force: :cascade do |t|
    t.string "slug", null: false
    t.string "appearance_slug", null: false
    t.text "image_url", null: false
    t.text "hosted_url"
    t.text "thumb_url"
    t.text "page_url"
    t.text "title"
    t.integer "width"
    t.integer "height"
    t.text "query"
    t.string "provider"
    t.integer "position"
    t.boolean "chosen", default: false, null: false
    t.datetime "chosen_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["appearance_slug", "chosen"], name: "index_uniform_photos_per_look"
    t.index ["appearance_slug", "image_url"], name: "index_uniform_photos_unique_per_look", unique: true
    t.index ["slug"], name: "index_appearance_uniform_photos_on_slug", unique: true
  end

  create_table "appearances", force: :cascade do |t|
    t.string "base_appearance_slug"
    t.string "character_slug"
    t.string "colorway"
    t.datetime "created_at", null: false
    t.string "descriptor", null: false
    t.text "generation_notes"
    t.string "higgsfield_reference_id"
    t.datetime "higgsfield_reference_minted_at"
    t.string "higgsfield_reference_status"
    t.datetime "higgsfield_reference_synced_at"
    t.boolean "iced", default: false, null: false
    t.integer "jersey_number"
    t.string "video_slug"
    t.integer "performer_ordinal"
    t.string "person_slug"
    t.integer "position"
    t.string "reference_url"
    t.datetime "retired_at"
    t.text "sheet_build_error"
    t.datetime "sheet_build_finished_at"
    t.datetime "sheet_build_started_at"
    t.string "sheet_build_state"
    t.string "slug", null: false
    t.string "stage"
    t.string "team_slug"
    t.datetime "updated_at", null: false
    t.string "body_archetype_slug"
    t.index ["base_appearance_slug"], name: "index_appearances_one_live_twin_per_base", unique: true, where: "((base_appearance_slug IS NOT NULL) AND (retired_at IS NULL))"
    t.index ["character_slug", "descriptor"], name: "index_appearances_live_per_character", unique: true, where: "(retired_at IS NULL)"
    t.index ["character_slug"], name: "index_appearances_on_character_slug"
    t.index ["higgsfield_reference_id"], name: "index_appearances_on_higgsfield_reference_id", unique: true, where: "(higgsfield_reference_id IS NOT NULL)"
    t.index ["person_slug", "descriptor"], name: "index_appearances_live_per_person", unique: true, where: "(retired_at IS NULL)"
    t.index ["slug"], name: "index_appearances_on_slug", unique: true
    t.index ["stage", "position"], name: "index_appearances_board_rank", where: "(retired_at IS NULL)"
    t.index ["video_slug", "performer_ordinal"], name: "index_appearances_one_live_look_per_performer", unique: true, where: "((video_slug IS NOT NULL) AND (retired_at IS NULL))"
    t.check_constraint "num_nonnulls(person_slug, character_slug) = 1", name: "appearances_exactly_one_owner"
    t.check_constraint "stage::text = ANY (ARRAY['designed'::character varying::text, 'defined'::character varying::text, 'source'::character varying::text, 'model'::character varying::text, 'generation'::character varying::text])", name: "appearances_stage_known"
  end

  create_table "apps", force: :cascade do |t|
    t.string "color"
    t.datetime "created_at", null: false
    t.text "description"
    t.string "emoji"
    t.string "name", null: false
    t.integer "position", default: 0
    t.string "slug", null: false
    t.string "status", default: "active"
    t.datetime "updated_at", null: false
    t.string "package_tier"
    t.datetime "cto_cap_lifted_at"
    t.string "cto_cap_lifted_by"
    t.jsonb "theme_colors"
    t.string "preview_version"
    t.jsonb "backup_status", default: {}, null: false
    t.index ["slug"], name: "index_apps_on_slug", unique: true
  end

  create_table "arenas", force: :cascade do |t|
    t.string "address"
    t.string "city"
    t.string "country"
    t.datetime "created_at", null: false
    t.string "location"
    t.string "name", null: false
    t.string "slug", null: false
    t.string "state"
    t.string "timezone"
    t.datetime "updated_at", null: false
    t.index ["slug"], name: "index_arenas_on_slug", unique: true
  end

  create_table "artifact_subjects", force: :cascade do |t|
    t.string "appearance_slug"
    t.string "artifact_slug", null: false
    t.string "character_slug"
    t.datetime "created_at", null: false
    t.integer "ordinal", default: 1, null: false
    t.string "person_slug"
    t.string "role"
    t.datetime "updated_at", null: false
    t.index ["appearance_slug"], name: "index_artifact_subjects_on_appearance_slug"
    t.index ["artifact_slug", "character_slug"], name: "index_artifact_subjects_on_artifact_and_character", unique: true, where: "(character_slug IS NOT NULL)"
    t.index ["artifact_slug", "person_slug"], name: "index_artifact_subjects_on_artifact_slug_and_person_slug", unique: true
    t.index ["character_slug"], name: "index_artifact_subjects_on_character_slug"
    t.index ["person_slug"], name: "index_artifact_subjects_on_person_slug"
    t.check_constraint "num_nonnulls(person_slug, character_slug) = 1", name: "artifact_subjects_exactly_one_owner"
  end

  create_table "artifacts", force: :cascade do |t|
    t.datetime "approved_at"
    t.string "approved_by"
    t.integer "billable_units"
    t.string "brief_slug"
    t.decimal "cost_usd", precision: 10, scale: 4
    t.datetime "created_at", null: false
    t.string "generator"
    t.string "generator_endpoint"
    t.string "generator_version"
    t.string "image_url"
    t.string "kind", null: false
    t.text "prompt"
    t.datetime "retired_at"
    t.bigint "seed"
    t.string "slug", null: false
    t.string "source"
    t.datetime "updated_at", null: false
    t.index ["brief_slug"], name: "index_artifacts_on_brief_slug"
    t.index ["generator", "retired_at"], name: "index_artifacts_on_generator_and_retired_at", where: "(generator IS NOT NULL)"
    t.index ["kind", "retired_at"], name: "index_artifacts_on_kind_and_retired_at"
    t.index ["slug"], name: "index_artifacts_on_slug", unique: true
  end

  create_table "artist_aliases", force: :cascade do |t|
    t.string "artist_slug", null: false
    t.datetime "created_at", null: false
    t.string "locale", default: "en", null: false
    t.string "name", null: false
    t.datetime "updated_at", null: false
    t.index ["artist_slug", "name", "locale"], name: "index_artist_aliases_on_artist_slug_and_name_and_locale", unique: true
    t.index ["name"], name: "index_artist_aliases_on_name"
  end

  create_table "artist_memberships", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "end_year"
    t.string "group_artist_slug", null: false
    t.string "member_artist_slug", null: false
    t.integer "start_year"
    t.datetime "updated_at", null: false
    t.index "member_artist_slug, group_artist_slug, COALESCE(start_year, 0)", name: "index_artist_memberships_on_stint", unique: true
    t.index ["group_artist_slug"], name: "index_artist_memberships_on_group_artist_slug"
  end

  create_table "artists", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "discogs_id"
    t.string "kind", null: false
    t.string "musicbrainz_id"
    t.string "name", null: false
    t.string "person_slug"
    t.string "slug", null: false
    t.string "sort_name", null: false
    t.string "spotify_id"
    t.datetime "updated_at", null: false
    t.string "wikidata_id"
    t.index ["musicbrainz_id"], name: "index_artists_on_musicbrainz_id"
    t.index ["name"], name: "index_artists_on_name"
    t.index ["person_slug"], name: "index_artists_on_person_slug"
    t.index ["slug"], name: "index_artists_on_slug", unique: true
    t.index ["spotify_id"], name: "index_artists_on_spotify_id"
    t.index ["wikidata_id"], name: "index_artists_on_wikidata_id", unique: true
  end

  create_table "athlete_grades", force: :cascade do |t|
    t.string "athlete_slug", null: false
    t.float "coverage_grade_pff"
    t.datetime "created_at", null: false
    t.float "defense_grade_pff"
    t.float "fg_grade_pff"
    t.integer "games_played"
    t.jsonb "grade_ranges"
    t.float "kickoff_grade_pff"
    t.float "offense_grade_pff"
    t.float "overall_grade_pff"
    t.float "pass_block_grade_pff"
    t.float "pass_grade_pff"
    t.float "pass_route_grade_pff"
    t.float "pass_rush_grade_pff"
    t.integer "position_pass_grade"
    t.integer "position_pass_rank"
    t.integer "position_run_grade"
    t.integer "position_run_rank"
    t.float "punting_grade_pff"
    t.float "return_grade_pff"
    t.float "run_block_grade_pff"
    t.float "run_grade_pff"
    t.float "rush_defense_grade_pff"
    t.string "season_slug", null: false
    t.string "slug", null: false
    t.integer "snaps"
    t.datetime "updated_at", null: false
    t.index ["athlete_slug", "season_slug"], name: "index_athlete_grades_on_athlete_slug_and_season_slug", unique: true
    t.index ["athlete_slug"], name: "index_athlete_grades_on_athlete_slug"
    t.index ["position_pass_rank"], name: "index_athlete_grades_on_position_pass_rank"
    t.index ["position_run_rank"], name: "index_athlete_grades_on_position_run_rank"
    t.index ["season_slug"], name: "index_athlete_grades_on_season_slug"
    t.index ["slug"], name: "index_athlete_grades_on_slug", unique: true
  end

  create_table "athletes", force: :cascade do |t|
    t.string "build"
    t.datetime "created_at", null: false
    t.integer "draft_pick"
    t.integer "draft_round"
    t.integer "draft_year"
    t.string "espn_headshot_url"
    t.string "espn_id"
    t.string "gsis_id"
    t.string "hair_description"
    t.integer "height_inches"
    t.integer "jersey_number"
    t.string "nflverse_id"
    t.string "otc_id"
    t.string "person_slug", null: false
    t.integer "pff_id"
    t.string "pfr_id"
    t.string "position"
    t.string "skin_tone"
    t.string "sleeper_id"
    t.string "slug", null: false
    t.string "sport", null: false
    t.string "team_slug"
    t.datetime "updated_at", null: false
    t.integer "weight_lbs"
    t.index ["espn_id"], name: "index_athletes_on_espn_id"
    t.index ["gsis_id"], name: "index_athletes_on_gsis_id", unique: true
    t.index ["nflverse_id"], name: "index_athletes_on_nflverse_id", unique: true
    t.index ["otc_id"], name: "index_athletes_on_otc_id", unique: true
    t.index ["person_slug"], name: "index_athletes_on_person_slug", unique: true
    t.index ["pff_id"], name: "index_athletes_on_pff_id", unique: true
    t.index ["pfr_id"], name: "index_athletes_on_pfr_id", unique: true
    t.index ["position"], name: "index_athletes_on_position"
    t.index ["sleeper_id"], name: "index_athletes_on_sleeper_id", unique: true
    t.index ["slug"], name: "index_athletes_on_slug", unique: true
    t.index ["sport"], name: "index_athletes_on_sport"
    t.index ["team_slug"], name: "index_athletes_on_team_slug"
    t.index ["updated_at"], name: "index_athletes_on_updated_at"
  end

  create_table "body_archetypes", force: :cascade do |t|
    t.string "slug", null: false
    t.string "name", null: false
    t.text "description", null: false
    t.string "position_hints", default: [], null: false, array: true
    t.integer "position", default: 0, null: false
    t.text "image_url"
    t.text "image_prompt"
    t.datetime "generated_at"
    t.bigint "billable_units"
    t.string "generation_state"
    t.datetime "generation_started_at"
    t.text "generation_error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["slug"], name: "index_body_archetypes_on_slug", unique: true
  end

  create_table "book_closes", force: :cascade do |t|
    t.string "entity", null: false
    t.string "month", null: false
    t.string "status", null: false
    t.string "sheet_file_id"
    t.string "pdf_file_id"
    t.integer "unclassified_count", default: 0, null: false
    t.jsonb "summary", default: {}, null: false
    t.string "generated_by"
    t.datetime "generated_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "lender_sheet_file_id"
    t.string "lender_pdf_file_id"
    t.datetime "lender_generated_at"
    t.index ["entity", "month"], name: "index_book_closes_on_entity_and_month", unique: true
    t.check_constraint "status::text = ANY (ARRAY['draft'::character varying::text, 'final'::character varying::text])", name: "book_closes_status_known"
  end

  create_table "book_entries", force: :cascade do |t|
    t.bigint "book_statement_id", null: false
    t.string "entity", null: false
    t.string "account_key", null: false
    t.integer "position", null: false
    t.date "posted_on", null: false
    t.bigint "amount_cents", null: false
    t.string "section", null: false
    t.string "description", null: false
    t.string "category"
    t.string "purpose"
    t.string "classified_by"
    t.text "note"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "classified_at"
    t.index ["book_statement_id", "position"], name: "index_book_entries_on_book_statement_id_and_position", unique: true
    t.index ["book_statement_id"], name: "index_book_entries_on_book_statement_id"
    t.index ["entity", "category"], name: "index_book_entries_on_entity_and_category"
    t.index ["entity", "classified_at"], name: "index_book_entries_on_entity_and_classified_at"
    t.index ["entity", "posted_on"], name: "index_book_entries_on_entity_and_posted_on"
  end

  create_table "book_statements", force: :cascade do |t|
    t.string "entity", null: false
    t.string "account_key", null: false
    t.date "period_start", null: false
    t.date "period_end", null: false
    t.bigint "opening_cents", null: false
    t.bigint "credits_cents", default: 0, null: false
    t.bigint "debits_cents", default: 0, null: false
    t.bigint "service_charges_cents", default: 0, null: false
    t.bigint "closing_cents", null: false
    t.string "source_sha256", null: false
    t.string "source_name"
    t.string "inbox_file_id"
    t.string "drive_file_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["entity", "account_key", "period_start", "period_end"], name: "index_book_statements_on_period", unique: true
    t.index ["entity", "source_sha256"], name: "index_book_statements_on_entity_and_source_sha256", unique: true
    t.index ["inbox_file_id"], name: "index_book_statements_on_inbox_file_id"
  end

  create_table "brand_kit_apps", force: :cascade do |t|
    t.string "brand", null: false
    t.string "app_slug", null: false
    t.datetime "used_at"
    t.string "used_by"
    t.datetime "applied_saved_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["app_slug"], name: "index_brand_kit_apps_on_app_slug"
    t.index ["brand", "app_slug"], name: "index_brand_kit_apps_on_brand_and_app_slug", unique: true
  end

  create_table "brand_kits", force: :cascade do |t|
    t.string "brand", null: false
    t.jsonb "navbar_choice"
    t.jsonb "stacked_choice"
    t.text "notes"
    t.string "updated_by"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "icon_choice"
    t.datetime "saved_at"
    t.jsonb "motion_choice"
    t.index ["brand"], name: "index_brand_kits_on_brand", unique: true
  end

  create_table "brand_marketing_kits", force: :cascade do |t|
    t.string "brand", null: false
    t.string "drive_url", null: false
    t.string "owner"
    t.datetime "published_at"
    t.string "published_by"
    t.datetime "published_saved_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["brand"], name: "index_brand_marketing_kits_on_brand", unique: true
  end

  create_table "broadcast_deliveries", force: :cascade do |t|
    t.string "bounce_kind"
    t.datetime "bounced_at"
    t.bigint "broadcast_id", null: false
    t.integer "click_count", default: 0, null: false
    t.datetime "clicked_at"
    t.datetime "complained_at"
    t.bigint "contact_id", null: false
    t.datetime "created_at", null: false
    t.datetime "delivered_at"
    t.datetime "human_clicked_at"
    t.datetime "human_opened_at"
    t.integer "open_count", default: 0, null: false
    t.datetime "opened_at"
    t.string "provider_message_id"
    t.datetime "sent_at"
    t.string "token", null: false
    t.datetime "unsubscribed_at"
    t.datetime "updated_at", null: false
    t.index ["broadcast_id", "contact_id"], name: "index_broadcast_deliveries_on_broadcast_id_and_contact_id", unique: true
    t.index ["broadcast_id"], name: "index_broadcast_deliveries_on_broadcast_id"
    t.index ["contact_id"], name: "index_broadcast_deliveries_on_contact_id"
    t.index ["provider_message_id"], name: "index_broadcast_deliveries_on_provider_message_id", unique: true, where: "(provider_message_id IS NOT NULL)"
    t.index ["token"], name: "index_broadcast_deliveries_on_token", unique: true
  end

  create_table "broadcasts", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "header"
    t.string "hero_url"
    t.string "preview_text"
    t.datetime "sent_at"
    t.string "slug", null: false
    t.string "status", default: "draft", null: false
    t.string "subheader"
    t.string "subject", default: "", null: false
    t.string "survivor_url"
    t.string "target_list"
    t.string "template_key", null: false
    t.string "turf_totals_url"
    t.datetime "updated_at", null: false
    t.index ["slug"], name: "index_broadcasts_on_slug", unique: true
    t.index ["status"], name: "index_broadcasts_on_status"
    t.check_constraint "status::text = ANY (ARRAY['draft'::character varying::text, 'sent'::character varying::text])", name: "broadcasts_status_known"
  end

  create_table "builders", force: :cascade do |t|
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.string "github_avatar_url"
    t.text "github_bio"
    t.string "github_blog"
    t.string "github_company"
    t.string "github_email"
    t.string "github_login", null: false
    t.string "github_name"
    t.string "github_profile_url"
    t.string "github_twitter_username"
    t.boolean "included_in_roster", default: true, null: false
    t.bigint "person_id", null: false
    t.string "primary_language"
    t.jsonb "raw_profile", default: {}, null: false
    t.integer "source_contributions"
    t.string "source_dataset"
    t.integer "source_rank"
    t.string "source_url"
    t.datetime "updated_at", null: false
    t.index ["active", "included_in_roster"], name: "index_builders_on_active_and_included_in_roster"
    t.index ["github_login"], name: "index_builders_on_github_login", unique: true
    t.index ["person_id"], name: "index_builders_on_person_id"
    t.index ["primary_language", "active"], name: "index_builders_on_primary_language_and_active"
    t.index ["source_dataset"], name: "index_builders_on_source_dataset"
  end

  create_table "characters", force: :cascade do |t|
    t.string "avatar_url"
    t.text "bio"
    t.string "brand"
    t.datetime "created_at", null: false
    t.string "default_appearance_slug"
    t.string "kind", null: false
    t.string "name", null: false
    t.text "personality"
    t.datetime "retired_at"
    t.string "slug", null: false
    t.datetime "updated_at", null: false
    t.text "voice_notes"
    t.index ["brand"], name: "index_characters_on_brand"
    t.index ["slug"], name: "index_characters_on_slug", unique: true
    t.check_constraint "kind::text = ANY (ARRAY['mascot'::character varying::text, 'puppet'::character varying::text])", name: "characters_kind_known"
  end

  create_table "ci_check_jobs", force: :cascade do |t|
    t.datetime "completed_at"
    t.string "conclusion"
    t.datetime "created_at", null: false
    t.string "head_branch"
    t.string "head_sha", null: false
    t.bigint "job_id", null: false
    t.string "name"
    t.string "repo", null: false
    t.bigint "run_id"
    t.datetime "started_at"
    t.string "status", null: false
    t.datetime "updated_at", null: false
    t.string "workflow_name"
    t.index ["job_id"], name: "index_ci_check_jobs_on_job_id", unique: true
    t.index ["repo", "head_sha"], name: "index_ci_check_jobs_on_repo_and_head_sha"
  end

  create_table "coach_rankings", force: :cascade do |t|
    t.string "coach_slug", null: false
    t.datetime "created_at", null: false
    t.integer "rank", null: false
    t.string "rank_type", null: false
    t.string "season_slug", null: false
    t.string "slug", null: false
    t.string "tier"
    t.datetime "updated_at", null: false
    t.index ["coach_slug", "rank_type", "season_slug"], name: "index_coach_rankings_unique_type_season", unique: true
    t.index ["coach_slug"], name: "index_coach_rankings_on_coach_slug"
    t.index ["season_slug"], name: "index_coach_rankings_on_season_slug"
    t.index ["slug"], name: "index_coach_rankings_on_slug", unique: true
  end

  create_table "coaches", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "espn_headshot_url"
    t.string "espn_id"
    t.string "lean"
    t.string "person_slug", null: false
    t.string "role", null: false
    t.string "slug", null: false
    t.string "sport", null: false
    t.string "team_slug", null: false
    t.datetime "updated_at", null: false
    t.index ["espn_id"], name: "index_coaches_on_espn_id"
    t.index ["person_slug", "team_slug", "role"], name: "index_coaches_unique_role", unique: true
    t.index ["person_slug"], name: "index_coaches_on_person_slug"
    t.index ["slug"], name: "index_coaches_on_slug", unique: true
    t.index ["sport"], name: "index_coaches_on_sport"
    t.index ["team_slug"], name: "index_coaches_on_team_slug"
  end

  create_table "communications", force: :cascade do |t|
    t.jsonb "access", default: {}, null: false
    t.text "ask_text"
    t.text "body_text"
    t.string "channel", null: false
    t.datetime "created_at", null: false
    t.string "deliverable_url"
    t.string "direction"
    t.datetime "due_at"
    t.string "entity"
    t.string "external_id"
    t.jsonb "key_points", default: [], null: false
    t.string "kind", null: false
    t.datetime "occurred_at"
    t.string "owner"
    t.jsonb "participants", default: [], null: false
    t.boolean "privileged", default: false, null: false
    t.text "processing"
    t.string "source_ref"
    t.string "status"
    t.string "subject"
    t.text "summary"
    t.jsonb "tags", default: [], null: false
    t.string "thread_key"
    t.datetime "updated_at", null: false
    t.index ["channel", "external_id"], name: "index_communications_on_channel_and_external_id", unique: true
    t.index ["entity", "kind", "status"], name: "index_communications_on_entity_and_kind_and_status"
    t.index ["occurred_at"], name: "index_communications_on_occurred_at"
    t.index ["thread_key"], name: "index_communications_on_thread_key"
  end

  create_table "contact_submissions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "disclosure_text", null: false
    t.string "disclosure_version", null: false
    t.string "email", null: false
    t.string "ip_address"
    t.text "message", null: false
    t.string "name", null: false
    t.string "phone"
    t.boolean "sms_care_consent", default: false, null: false
    t.boolean "sms_declined", default: false, null: false
    t.boolean "sms_marketing_consent", default: false, null: false
    t.string "spam_reason"
    t.datetime "updated_at", null: false
    t.text "user_agent"
    t.jsonb "source", default: {}, null: false
    t.index "lower((email)::text)", name: "index_contact_submissions_on_lower_email"
    t.index ["created_at"], name: "index_contact_submissions_on_created_at"
  end

  create_table "contacts", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "email", null: false
    t.string "first_name"
    t.string "last_name"
    t.string "source"
    t.boolean "subscribed", default: true, null: false
    t.string "tags", default: [], null: false, array: true
    t.jsonb "traits", default: {}, null: false
    t.string "unsubscribe_reason"
    t.string "unsubscribe_token", null: false
    t.datetime "unsubscribed_at"
    t.datetime "updated_at", null: false
    t.string "verification_status"
    t.string "verification_sub_status"
    t.datetime "verified_at"
    t.index "lower((email)::text)", name: "index_contacts_on_lower_email", unique: true
    t.index ["tags"], name: "index_contacts_on_tags", using: :gin
    t.index ["unsubscribe_token"], name: "index_contacts_on_unsubscribe_token", unique: true
    t.index ["verification_status"], name: "index_contacts_on_verification_status"
  end

  create_table "contents", force: :cascade do |t|
    t.datetime "artifacts_approved_at"
    t.datetime "assembled_at"
    t.datetime "asset_at"
    t.jsonb "caption_variants", default: []
    t.text "captions"
    t.string "claim_session"
    t.datetime "claimed_at"
    t.string "claimed_by"
    t.string "colorway"
    t.integer "comments_count"
    t.string "content_type", default: "tiktok_video"
    t.datetime "created_at", null: false
    t.text "description"
    t.integer "duration_seconds"
    t.string "final_video_url"
    t.jsonb "game_facts", default: {}, null: false
    t.string "game_slug"
    t.jsonb "hashtags", default: []
    t.jsonb "hook_ideas", default: []
    t.string "hook_image_url"
    t.datetime "hooked_at"
    t.integer "likes"
    t.boolean "logo_overlay", default: true
    t.jsonb "music_suggestions", default: []
    t.string "music_track"
    t.string "platform", default: "tiktok"
    t.integer "position"
    t.string "post_id"
    t.string "post_url"
    t.datetime "posted_at"
    t.string "qb_player_slug"
    t.integer "reference_video_end"
    t.integer "reference_video_start"
    t.string "reference_video_url"
    t.text "review_notes"
    t.datetime "reviewed_at"
    t.string "rival_team_slug"
    t.jsonb "scene_assets", default: []
    t.jsonb "scenes", default: []
    t.text "script_text"
    t.datetime "scripted_at"
    t.integer "selected_hook_index"
    t.integer "shares"
    t.string "skill_player_slug"
    t.string "slug", null: false
    t.string "source_news_slug"
    t.string "source_type"
    t.string "stage", default: "idea", null: false
    t.string "team_slug"
    t.jsonb "text_overlays", default: []
    t.string "title", null: false
    t.datetime "updated_at", null: false
    t.integer "views"
    t.string "workflow", default: "video", null: false
    t.index ["game_slug", "workflow"], name: "index_contents_on_game_slug_and_workflow_when_present", unique: true, where: "(game_slug IS NOT NULL)"
    t.index ["rival_team_slug"], name: "index_contents_on_rival_team_slug"
    t.index ["slug"], name: "index_contents_on_slug", unique: true
    t.index ["source_news_slug"], name: "index_contents_on_source_news_slug"
    t.index ["stage", "claimed_at"], name: "index_contents_on_stage_and_claimed_at"
    t.index ["stage", "position"], name: "index_contents_on_stage_and_position"
    t.index ["stage"], name: "index_contents_on_stage"
    t.index ["team_slug"], name: "index_contents_on_team_slug"
    t.index ["workflow"], name: "index_contents_on_workflow"
    t.check_constraint "stage::text = ANY (ARRAY['idea'::character varying::text, 'hook'::character varying::text, 'script'::character varying::text, 'assets'::character varying::text, 'assembly'::character varying::text, 'posted'::character varying::text, 'reviewed'::character varying::text])", name: "contents_stage_known"
  end

  create_table "contracts", force: :cascade do |t|
    t.bigint "annual_value_cents"
    t.string "contract_type", default: "active"
    t.datetime "created_at", null: false
    t.date "expires_at"
    t.string "person_slug", null: false
    t.string "position"
    t.string "slug", null: false
    t.string "team_slug", null: false
    t.datetime "updated_at", null: false
    t.index ["contract_type"], name: "index_contracts_on_contract_type"
    t.index ["expires_at"], name: "index_contracts_on_expires_at"
    t.index ["person_slug", "team_slug"], name: "index_contracts_on_person_slug_and_team_slug", unique: true
    t.index ["person_slug"], name: "index_contracts_on_person_slug"
    t.index ["slug"], name: "index_contracts_on_slug", unique: true
    t.index ["team_slug"], name: "index_contracts_on_team_slug"
  end

  create_table "credential_records", force: :cascade do |t|
    t.string "category"
    t.datetime "created_at", null: false
    t.string "credential_vault_slug", null: false
    t.string "entity"
    t.text "notes"
    t.text "scope_summary"
    t.string "service", null: false
    t.string "status", default: "filed", null: false
    t.string "title", null: false
    t.datetime "updated_at", null: false
    t.string "url"
    t.string "used_by"
    t.index ["credential_vault_slug", "title"], name: "index_credential_records_on_credential_vault_slug_and_title", unique: true
    t.index ["service"], name: "index_credential_records_on_service"
    t.index ["status"], name: "index_credential_records_on_status"
    t.check_constraint "status::text = ANY (ARRAY['filed'::character varying::text, 'empty'::character varying::text, 'retired'::character varying::text, 'missing'::character varying::text])", name: "credential_records_status_known"
  end

  create_table "credential_vaults", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "entity", null: false
    t.string "icon_scope"
    t.string "lane", null: false
    t.string "name", null: false
    t.text "purpose"
    t.string "slug", null: false
    t.string "status", default: "active", null: false
    t.datetime "updated_at", null: false
    t.string "workspace_domain"
    t.index ["slug"], name: "index_credential_vaults_on_slug", unique: true
    t.index ["workspace_domain"], name: "index_credential_vaults_on_workspace_domain"
    t.check_constraint "status::text = ANY (ARRAY['active'::character varying::text, 'reserved'::character varying::text, 'retired'::character varying::text])", name: "credential_vaults_status_known"
  end

  create_table "csp_reports", force: :cascade do |t|
    t.string "fingerprint", null: false
    t.string "document_path", null: false
    t.string "directive", null: false
    t.string "blocked_uri", null: false
    t.string "source_file"
    t.integer "line_number"
    t.string "sample"
    t.string "disposition"
    t.string "user_agent"
    t.integer "count", default: 1, null: false
    t.datetime "first_seen_at", null: false
    t.datetime "last_seen_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["fingerprint"], name: "index_csp_reports_on_fingerprint", unique: true
    t.index ["last_seen_at"], name: "index_csp_reports_on_last_seen_at"
  end

  create_table "depth_chart_entries", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "depth", null: false
    t.string "depth_chart_slug", null: false
    t.string "formation_slot"
    t.boolean "locked", default: false, null: false
    t.string "person_slug", null: false
    t.string "position", null: false
    t.string "side", null: false
    t.datetime "updated_at", null: false
    t.index ["depth_chart_slug", "person_slug", "position"], name: "idx_dce_unique", unique: true
    t.index ["depth_chart_slug", "position", "depth"], name: "idx_on_depth_chart_slug_position_depth_8e80d39ff6"
    t.index ["depth_chart_slug"], name: "index_depth_chart_entries_on_depth_chart_slug"
    t.index ["formation_slot"], name: "index_depth_chart_entries_on_formation_slot"
  end

  create_table "depth_charts", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "slug", null: false
    t.string "team_slug", null: false
    t.datetime "updated_at", null: false
    t.index ["slug"], name: "index_depth_charts_on_slug", unique: true
    t.index ["team_slug"], name: "index_depth_charts_on_team_slug", unique: true
  end

  create_table "desk_capture_items", force: :cascade do |t|
    t.jsonb "attachments", default: [], null: false
    t.text "body_text"
    t.datetime "created_at", null: false
    t.string "entity_hint"
    t.text "filed_note"
    t.string "from_addr"
    t.bigint "history_id"
    t.string "message_id"
    t.datetime "received_at"
    t.string "s3_key", null: false
    t.string "source", default: "resend", null: false
    t.string "status", default: "received", null: false
    t.string "subject"
    t.datetime "updated_at", null: false
    t.index ["s3_key"], name: "index_desk_capture_items_on_s3_key", unique: true
    t.index ["source", "history_id"], name: "index_desk_capture_items_on_source_and_history_id"
    t.index ["status", "received_at"], name: "index_desk_capture_items_on_status_and_received_at"
    t.check_constraint "status::text = ANY (ARRAY['received'::character varying::text, 'quarantined'::character varying::text, 'filed'::character varying::text, 'ignored'::character varying::text])", name: "desk_capture_items_status_known"
  end

  create_table "desk_records", force: :cascade do |t|
    t.string "actor"
    t.string "ahead"
    t.integer "app_port"
    t.string "app_slug"
    t.string "base_ref"
    t.string "behind"
    t.string "branch"
    t.boolean "cleanup_candidate", default: false, null: false
    t.string "commit_subject"
    t.datetime "created_at", null: false
    t.string "database"
    t.string "desk_slug"
    t.boolean "dirty", default: false, null: false
    t.string "head"
    t.string "health"
    t.string "label"
    t.datetime "last_seen_at"
    t.jsonb "leaked_processes", default: [], null: false
    t.string "local_url"
    t.boolean "merged", default: false, null: false
    t.jsonb "payload", default: {}, null: false
    t.text "rationale"
    t.text "reason"
    t.datetime "recorded_at"
    t.integer "redis_db"
    t.date "resolved_on"
    t.text "safe_delete_condition"
    t.string "safety"
    t.string "source"
    t.string "status", default: "live", null: false
    t.string "task_slug"
    t.string "task_url"
    t.datetime "updated_at", null: false
    t.text "withheld_reason"
    t.string "worktree_path", null: false
    t.index "((payload ->> 'import_key'::text))", name: "index_desk_records_on_import_key", unique: true, where: "((payload ->> 'import_key'::text) IS NOT NULL)"
    t.index ["app_slug"], name: "index_desk_records_on_app_slug"
    t.index ["last_seen_at"], name: "index_desk_records_on_last_seen_at"
    t.index ["resolved_on"], name: "index_desk_records_on_resolved_on"
    t.index ["status"], name: "index_desk_records_on_status"
    t.index ["worktree_path", "resolved_on"], name: "index_desk_records_on_worktree_path_and_resolved_on"
    t.check_constraint "status::text = ANY (ARRAY['live'::character varying::text, 'candidate'::character varying::text, 'removing'::character varying::text, 'removed'::character varying::text, 'leaked'::character varying::text])", name: "desk_records_status_known"
  end

  create_table "desk_snapshots", force: :cascade do |t|
    t.jsonb "capacity", default: {}, null: false
    t.datetime "created_at", null: false
    t.integer "desk_count", default: 0, null: false
    t.datetime "generated_at", null: false
    t.string "hub_dir"
    t.string "projects_dir"
    t.jsonb "redis_db_range", default: {}, null: false
    t.jsonb "summary", default: {}, null: false
    t.datetime "updated_at", null: false
    t.index ["generated_at"], name: "index_desk_snapshots_on_generated_at"
  end

  create_table "devops_shifts", force: :cascade do |t|
    t.datetime "acquired_at"
    t.datetime "claim_expires_at"
    t.string "claim_nonce"
    t.string "claimed_session"
    t.datetime "created_at", null: false
    t.string "holder_label"
    t.string "lane", null: false
    t.datetime "updated_at", null: false
    t.index ["lane"], name: "index_devops_shifts_on_lane", unique: true
  end

  create_table "discord_channels", force: :cascade do |t|
    t.string "guild_external_id", null: false
    t.string "external_id", null: false
    t.string "name", null: false
    t.string "kind", null: false
    t.string "parent_external_id"
    t.string "category_name"
    t.integer "position"
    t.boolean "postable", default: false, null: false
    t.datetime "archived_at"
    t.datetime "synced_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "postable_souls", default: [], null: false, array: true
    t.index ["archived_at"], name: "index_discord_channels_on_archived_at"
    t.index ["guild_external_id", "external_id"], name: "index_discord_channels_on_guild_external_id_and_external_id", unique: true
  end

  create_table "dream_approvals", force: :cascade do |t|
    t.string "dream_slug", null: false
    t.string "dream_home", null: false
    t.string "approved_by_slug"
    t.datetime "approved_at", null: false
    t.datetime "applied_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "via", default: "click", null: false
    t.text "clearance"
    t.string "session_id"
    t.index ["applied_at"], name: "index_dream_approvals_on_applied_at"
    t.index ["dream_home", "dream_slug"], name: "index_dream_approvals_on_dream_home_and_dream_slug", unique: true
    t.check_constraint "via::text = ANY (ARRAY['click'::character varying::text, 'chat'::character varying::text])", name: "dream_approvals_via"
  end

  create_table "dream_grades", force: :cascade do |t|
    t.string "dream_slug", null: false
    t.integer "score", null: false
    t.string "decision", null: false
    t.string "session_id", null: false
    t.bigint "agent_action_id"
    t.string "task_slug"
    t.string "mascot"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_at"], name: "index_dream_grades_on_created_at"
    t.index ["dream_slug", "created_at"], name: "index_dream_grades_on_dream_slug_and_created_at"
    t.index ["session_id", "dream_slug"], name: "index_dream_grades_on_session_id_and_dream_slug", unique: true
    t.check_constraint "score >= 0 AND score <= 2", name: "dream_grades_score_range"
  end

  create_table "dream_retirements", force: :cascade do |t|
    t.string "dream_home", null: false
    t.string "dream_slug", null: false
    t.string "retired_by_slug"
    t.datetime "retired_at", null: false
    t.datetime "applied_at"
    t.bigint "dream_swap_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "via", default: "click", null: false
    t.text "clearance"
    t.string "session_id"
    t.string "ruling", default: "retire", null: false
    t.index ["applied_at"], name: "index_dream_retirements_on_applied_at"
    t.index ["dream_home", "dream_slug"], name: "index_dream_retirements_on_dream_home_and_dream_slug", unique: true
    t.index ["dream_swap_id"], name: "index_dream_retirements_on_dream_swap_id"
    t.check_constraint "ruling::text = ANY (ARRAY['retire'::character varying::text, 'drop'::character varying::text])", name: "dream_retirements_ruling"
    t.check_constraint "via::text = ANY (ARRAY['click'::character varying::text, 'chat'::character varying::text])", name: "dream_retirements_via"
  end

  create_table "dream_swaps", force: :cascade do |t|
    t.string "session_id", null: false
    t.string "layer"
    t.string "in_home"
    t.string "in_slug"
    t.string "out_home"
    t.string "out_slug"
    t.string "reason", null: false
    t.string "task_slug"
    t.string "mascot"
    t.datetime "approved_at"
    t.string "approved_by_slug"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["approved_at"], name: "index_dream_swaps_on_approved_at"
    t.index ["created_at"], name: "index_dream_swaps_on_created_at"
    t.index ["session_id"], name: "index_dream_swaps_on_session_id", unique: true
  end

  create_table "drive_filings", force: :cascade do |t|
    t.string "mailbox", null: false
    t.string "action", null: false
    t.string "folder_path", null: false
    t.string "file_name"
    t.string "md5"
    t.bigint "byte_size"
    t.string "source"
    t.string "drive_file_id"
    t.boolean "applied", default: false, null: false
    t.boolean "duplicate", default: false, null: false
    t.string "requested_by", null: false
    t.text "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["mailbox", "created_at"], name: "index_drive_filings_on_mailbox_and_created_at"
    t.check_constraint "action::text = ANY (ARRAY['mkdir'::character varying::text, 'upload'::character varying::text])", name: "drive_filings_action_known"
  end

  create_table "egnyte_connections", force: :cascade do |t|
    t.string "domain", null: false
    t.string "username"
    t.text "access_token", null: false
    t.datetime "access_expires_at"
    t.text "refresh_token"
    t.string "connected_by"
    t.datetime "connected_at", null: false
    t.datetime "last_refreshed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["domain"], name: "index_egnyte_connections_on_domain", unique: true
  end

  create_table "email_brand_references", force: :cascade do |t|
    t.datetime "archived_at"
    t.string "brand_kit", null: false
    t.integer "byte_size", null: false
    t.string "content_type", null: false
    t.datetime "created_at", null: false
    t.integer "height"
    t.text "image_url", null: false
    t.string "label", null: false
    t.text "note"
    t.string "role", null: false
    t.string "slug", null: false
    t.datetime "updated_at", null: false
    t.string "uploaded_by"
    t.integer "width"
    t.index ["brand_kit", "archived_at"], name: "index_email_brand_references_on_brand_kit_and_archived_at"
    t.index ["slug"], name: "index_email_brand_references_on_slug", unique: true
  end

  create_table "email_events", force: :cascade do |t|
    t.bigint "broadcast_delivery_id", null: false
    t.datetime "created_at", null: false
    t.jsonb "data", default: {}, null: false
    t.string "kind", null: false
    t.string "link_key"
    t.boolean "machine", default: false, null: false
    t.datetime "occurred_at", null: false
    t.string "provider_event_id"
    t.string "source", null: false
    t.datetime "updated_at", null: false
    t.index ["broadcast_delivery_id", "kind"], name: "index_email_events_on_broadcast_delivery_id_and_kind"
    t.index ["broadcast_delivery_id"], name: "index_email_events_on_broadcast_delivery_id"
    t.index ["occurred_at"], name: "index_email_events_on_occurred_at"
    t.index ["provider_event_id"], name: "index_email_events_on_provider_event_id", unique: true, where: "(provider_event_id IS NOT NULL)"
  end

  create_table "email_image_briefs", force: :cascade do |t|
    t.string "alt_text"
    t.string "app", null: false
    t.string "approved_artifact_slug"
    t.string "brand_kit", null: false
    t.text "build_error"
    t.datetime "build_finished_at"
    t.datetime "build_started_at"
    t.string "build_state"
    t.datetime "created_at", null: false
    t.string "created_by"
    t.string "email_key", null: false
    t.datetime "exported_at"
    t.string "exported_to"
    t.string "generator_key"
    t.string "headline", null: false
    t.string "image_format", default: "jpg", null: false
    t.integer "max_rounds", default: 4, null: false
    t.string "preset", default: "header_2x1", null: false
    t.text "prompt_notes"
    t.integer "rounds_used", default: 0, null: false
    t.string "slug", null: false
    t.string "subtext"
    t.string "text_mode", default: "baked", null: false
    t.datetime "updated_at", null: false
    t.string "variant", default: "default", null: false
    t.index ["app", "email_key", "variant"], name: "index_email_image_briefs_on_app_and_email_key_and_variant", unique: true
    t.index ["slug"], name: "index_email_image_briefs_on_slug", unique: true
  end

  create_table "error_alerts", force: :cascade do |t|
    t.string "app_slug", null: false
    t.string "alert_fingerprint", null: false
    t.string "kind", null: false
    t.string "category", null: false
    t.string "error_class", null: false
    t.text "message"
    t.jsonb "backtrace", default: [], null: false
    t.jsonb "context", default: {}, null: false
    t.jsonb "mail_transport"
    t.string "engine_version"
    t.string "environment"
    t.string "source_error_log"
    t.integer "occurrences", default: 0, null: false
    t.integer "hour_occurrences", default: 0, null: false
    t.datetime "hour_started_at"
    t.datetime "first_seen_at", null: false
    t.datetime "last_seen_at", null: false
    t.datetime "last_posted_at"
    t.integer "posts_count", default: 0, null: false
    t.string "last_post_error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["app_slug", "alert_fingerprint"], name: "index_error_alerts_on_app_slug_and_alert_fingerprint", unique: true
    t.index ["last_seen_at"], name: "index_error_alerts_on_last_seen_at"
  end

  create_table "error_logs", force: :cascade do |t|
    t.text "backtrace"
    t.datetime "created_at", null: false
    t.text "inspect"
    t.text "message"
    t.bigint "parent_id"
    t.string "parent_name"
    t.string "parent_type"
    t.string "slug"
    t.bigint "target_id"
    t.string "target_name"
    t.string "target_type"
    t.datetime "updated_at", null: false
    t.index ["parent_type", "parent_id"], name: "index_error_logs_on_parent_type_and_parent_id"
    t.index ["slug"], name: "index_error_logs_on_slug", unique: true
    t.index ["target_type", "target_id"], name: "index_error_logs_on_target_type_and_target_id"
    t.check_constraint "slug IS NOT NULL", name: "error_logs_slug_present"
  end

  create_table "facts", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "key", null: false
    t.datetime "recorded_at", null: false
    t.string "recorded_by_session_slug", null: false
    t.datetime "retired_at"
    t.string "sensitivity", default: "ordinary", null: false
    t.string "slug", null: false
    t.string "source_kind", null: false
    t.string "source_note"
    t.string "source_ref", null: false
    t.string "subject_slug", null: false
    t.string "subject_type", null: false
    t.string "superseded_by_slug"
    t.datetime "updated_at", null: false
    t.text "value"
    t.index ["recorded_by_session_slug"], name: "index_facts_on_recorded_by_session_slug"
    t.index ["slug"], name: "index_facts_on_slug", unique: true
    t.index ["subject_type", "subject_slug", "key"], name: "index_facts_on_subject_type_and_subject_slug_and_key"
    t.index ["superseded_by_slug"], name: "index_facts_on_superseded_by_slug"
  end

  create_table "fathom_connections", force: :cascade do |t|
    t.string "account", null: false
    t.text "refresh_token", null: false
    t.string "connected_by"
    t.datetime "connected_at", null: false
    t.datetime "last_refreshed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["account"], name: "index_fathom_connections_on_account", unique: true
    t.index ["connected_at"], name: "index_fathom_connections_on_connected_at"
  end

  create_table "form_threads", force: :cascade do |t|
    t.string "channel", null: false
    t.string "channel_ref", null: false
    t.bigint "person_id", null: false
    t.bigint "source_message_id", null: false
    t.bigint "last_message_id"
    t.string "status", default: "planning", null: false
    t.string "closed_reason"
    t.string "filename", null: false
    t.string "blob_key", null: false
    t.string "form_sha256", null: false
    t.jsonb "extraction", default: {}, null: false
    t.text "state"
    t.integer "turns", default: 0, null: false
    t.string "drive_file_id"
    t.string "drive_link"
    t.datetime "filed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["channel", "channel_ref", "person_id", "status"], name: "index_form_threads_on_chat_and_status"
    t.index ["person_id"], name: "index_form_threads_on_person_id"
    t.index ["source_message_id"], name: "index_form_threads_on_source_message_id"
    t.check_constraint "status::text = ANY (ARRAY['planning'::character varying::text, 'asking'::character varying::text, 'filed'::character varying::text, 'closed'::character varying::text])", name: "form_threads_status_known"
  end

  create_table "games", force: :cascade do |t|
    t.string "away_team_slug", null: false
    t.datetime "created_at", null: false
    t.string "home_team_slug", null: false
    t.datetime "kickoff_at"
    t.string "location"
    t.string "slate_slug", null: false
    t.string "slug", null: false
    t.string "status", default: "scheduled"
    t.datetime "updated_at", null: false
    t.string "venue"
    t.index ["away_team_slug"], name: "index_games_on_away_team_slug"
    t.index ["home_team_slug"], name: "index_games_on_home_team_slug"
    t.index ["slate_slug"], name: "index_games_on_slate_slug"
    t.index ["slug"], name: "index_games_on_slug", unique: true
  end

  create_table "gate_runs", force: :cascade do |t|
    t.string "actor"
    t.integer "attempt", null: false
    t.datetime "created_at", null: false
    t.datetime "finished_at"
    t.string "key", null: false
    t.jsonb "metadata", default: {}, null: false
    t.jsonb "sops", default: [], null: false
    t.string "source"
    t.datetime "started_at", null: false
    t.string "subject_slug", null: false
    t.string "subject_type", null: false
    t.boolean "success"
    t.datetime "updated_at", null: false
    t.index ["subject_slug", "started_at"], name: "index_gate_runs_on_subject_slug_and_started_at"
    t.index ["subject_type", "subject_slug", "key", "attempt"], name: "index_gate_runs_on_subject_key_attempt", unique: true
    t.index ["subject_type", "subject_slug", "key"], name: "index_gate_runs_one_open_per_gate", unique: true, where: "(finished_at IS NULL)"
  end

  create_table "github_builder_commit_range_caches", force: :cascade do |t|
    t.integer "active_repos_count", default: 0, null: false
    t.decimal "bot_adjusted_builder_multiple", precision: 12, scale: 4
    t.integer "bot_adjusted_commits_count", default: 0, null: false
    t.decimal "builder_multiple", precision: 12, scale: 4
    t.string "cache_run_key", default: "legacy", null: false
    t.datetime "cached_at", null: false
    t.string "cohort", null: false
    t.jsonb "commit_shas", default: [], null: false
    t.integer "commits_count", default: 0, null: false
    t.datetime "created_at", null: false
    t.bigint "github_commit_range_id", null: false
    t.string "github_login", null: false
    t.integer "non_merge_commits_count", default: 0, null: false
    t.bigint "tracked_github_builder_id", null: false
    t.decimal "trailing_90d_avg_weekly_commits", precision: 12, scale: 4
    t.datetime "updated_at", null: false
    t.index ["cache_run_key", "tracked_github_builder_id", "github_commit_range_id"], name: "idx_builder_range_caches_on_run_key_builder_range"
    t.index ["cache_run_key"], name: "idx_builder_range_caches_on_cache_run_key"
    t.index ["github_commit_range_id", "cohort"], name: "idx_builder_range_caches_on_range_cohort"
    t.index ["github_commit_range_id"], name: "index_builder_range_caches_on_range_id"
    t.index ["github_login", "github_commit_range_id"], name: "idx_builder_range_caches_on_login_range"
    t.index ["tracked_github_builder_id", "github_commit_range_id"], name: "idx_builder_range_caches_on_builder_range", unique: true
    t.index ["tracked_github_builder_id"], name: "index_builder_range_caches_on_builder_id"
  end

  create_table "github_builder_index_weeks", force: :cascade do |t|
    t.integer "ai_builder_count", default: 0, null: false
    t.decimal "ai_builder_multiple", precision: 12, scale: 4
    t.integer "control_builder_count", default: 0, null: false
    t.decimal "control_builder_multiple", precision: 12, scale: 4
    t.datetime "created_at", null: false
    t.decimal "difficulty_adjusted_ai_builder_multiple", precision: 12, scale: 4
    t.text "notes"
    t.datetime "updated_at", null: false
    t.date "week_start_date", null: false
    t.index ["week_start_date"], name: "index_github_builder_index_weeks_on_week_start_date", unique: true
  end

  create_table "github_builder_weekly_metrics", force: :cascade do |t|
    t.integer "active_repos_count", default: 0, null: false
    t.decimal "bot_adjusted_builder_multiple", precision: 12, scale: 4
    t.integer "bot_adjusted_commits_count", default: 0, null: false
    t.decimal "builder_multiple", precision: 12, scale: 4
    t.string "cohort", null: false
    t.integer "commits_count", default: 0, null: false
    t.datetime "created_at", null: false
    t.string "github_login", null: false
    t.integer "non_merge_commits_count", default: 0, null: false
    t.decimal "trailing_90d_avg_weekly_commits", precision: 12, scale: 4
    t.datetime "updated_at", null: false
    t.date "week_start_date", null: false
    t.index ["github_login", "week_start_date"], name: "index_builder_weekly_metrics_on_login_week", unique: true
    t.index ["week_start_date", "cohort"], name: "idx_on_week_start_date_cohort_0406de51f1"
  end

  create_table "github_commit_observations", force: :cascade do |t|
    t.string "author_login"
    t.datetime "authored_at"
    t.datetime "committed_at"
    t.string "committer_login"
    t.datetime "created_at", null: false
    t.string "github_login", null: false
    t.string "html_url"
    t.boolean "is_bot", default: false, null: false
    t.boolean "is_merge", default: false, null: false
    t.text "message"
    t.jsonb "raw_payload", default: {}, null: false
    t.string "repo_full_name", null: false
    t.string "sha", null: false
    t.string "source_strategy", null: false
    t.datetime "updated_at", null: false
    t.index ["github_login", "authored_at"], name: "idx_on_github_login_authored_at_00ca1cd94c"
    t.index ["github_login", "committed_at"], name: "idx_on_github_login_committed_at_810ec88674"
    t.index ["repo_full_name", "sha", "github_login"], name: "index_commit_observations_on_repo_sha_login", unique: true
    t.index ["source_strategy"], name: "index_github_commit_observations_on_source_strategy"
  end

  create_table "github_commit_ranges", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "label", null: false
    t.datetime "updated_at", null: false
    t.date "week_end_date", null: false
    t.date "week_start_date", null: false
    t.index ["week_end_date"], name: "index_github_commit_ranges_on_week_end_date"
    t.index ["week_start_date"], name: "index_github_commit_ranges_on_week_start_date", unique: true
  end

  create_table "github_observation_windows", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "observed_through_at"
    t.datetime "updated_at", null: false
  end

  create_table "github_workflow_runs", force: :cascade do |t|
    t.string "conclusion"
    t.datetime "created_at", null: false
    t.string "head_branch"
    t.string "head_sha"
    t.string "html_url"
    t.string "repo", null: false
    t.integer "run_attempt"
    t.bigint "run_id", null: false
    t.datetime "run_started_at"
    t.string "status", null: false
    t.datetime "updated_at", null: false
    t.string "workflow_name"
    t.index ["head_sha"], name: "index_github_workflow_runs_on_head_sha"
    t.index ["repo", "head_branch", "run_started_at"], name: "index_github_workflow_runs_on_repo_branch_started", order: { run_started_at: "DESC NULLS LAST" }
    t.index ["run_id"], name: "index_github_workflow_runs_on_run_id", unique: true
  end

  create_table "gmail_changes", force: :cascade do |t|
    t.string "mailbox", null: false
    t.string "action", null: false
    t.text "query"
    t.string "label"
    t.integer "matched_count", default: 0, null: false
    t.integer "changed_count", default: 0, null: false
    t.boolean "applied", default: false, null: false
    t.string "requested_by", null: false
    t.text "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["mailbox", "created_at"], name: "index_gmail_changes_on_mailbox_and_created_at"
    t.check_constraint "action::text = ANY (ARRAY['read'::character varying::text, 'unread'::character varying::text, 'archive'::character varying::text, 'inbox'::character varying::text, 'spam'::character varying::text, 'not_spam'::character varying::text, 'label'::character varying::text, 'unlabel'::character varying::text, 'move'::character varying::text, 'filter'::character varying::text, 'unsubscribe'::character varying::text])", name: "gmail_changes_action_known"
  end

  create_table "google_connections", force: :cascade do |t|
    t.string "email", null: false
    t.text "refresh_token", null: false
    t.string "scope"
    t.string "connected_by"
    t.datetime "connected_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["connected_at"], name: "index_google_connections_on_connected_at"
    t.index ["email"], name: "index_google_connections_on_email", unique: true
    t.index ["user_id"], name: "index_google_connections_on_user_id"
  end

  create_table "google_drive_picks", force: :cascade do |t|
    t.bigint "google_connection_id", null: false
    t.string "file_id", null: false
    t.string "name", null: false
    t.string "mime_type"
    t.string "url"
    t.string "picked_by"
    t.datetime "picked_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["google_connection_id", "file_id"], name: "index_google_drive_picks_on_google_connection_id_and_file_id", unique: true
  end

  create_table "image_caches", force: :cascade do |t|
    t.integer "bytes"
    t.string "content_type"
    t.datetime "created_at", null: false
    t.bigint "owner_id"
    t.string "owner_type"
    t.string "purpose", null: false
    t.string "s3_key", null: false
    t.string "source_url"
    t.datetime "updated_at", null: false
    t.string "variant", null: false
    t.string "stored_in"
    t.index ["owner_type", "owner_id", "purpose", "variant"], name: "idx_image_caches_owner_purpose_variant", unique: true
    t.index ["owner_type", "owner_id"], name: "index_image_caches_on_owner"
    t.index ["s3_key"], name: "index_image_caches_on_s3_key", unique: true
  end

  create_table "import_runs", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "detail"
    t.datetime "finished_at"
    t.integer "rows_changed", default: 0
    t.integer "rows_seen", default: 0
    t.string "source", null: false
    t.datetime "started_at", null: false
    t.jsonb "stats", default: {}, null: false
    t.string "status", default: "running", null: false
    t.datetime "updated_at", null: false
    t.index ["source", "started_at"], name: "index_import_runs_on_source_and_started_at"
    t.check_constraint "status::text = ANY (ARRAY['running'::character varying::text, 'ok'::character varying::text, 'failed'::character varying::text])", name: "import_runs_status_known"
  end

  create_table "knowledge_sources", force: :cascade do |t|
    t.jsonb "access", default: {}, null: false
    t.datetime "created_at", null: false
    t.boolean "enabled", default: true, null: false
    t.string "entity"
    t.string "external_root_id", null: false
    t.string "kind", null: false
    t.string "last_walk_error"
    t.datetime "last_walked_at"
    t.string "name", null: false
    t.datetime "updated_at", null: false
    t.bigint "workspace_account_id"
    t.index ["kind", "external_root_id"], name: "index_knowledge_sources_on_kind_and_external_root_id", unique: true
    t.index ["workspace_account_id"], name: "index_knowledge_sources_on_workspace_account_id"
  end

  create_table "legacy_auth_uses", force: :cascade do |t|
    t.date "day", null: false
    t.string "endpoint", null: false
    t.string "caller", null: false
    t.integer "uses", default: 0, null: false
    t.datetime "last_used_at", null: false
    t.index ["day", "endpoint", "caller"], name: "index_legacy_auth_uses_on_day_and_endpoint_and_caller", unique: true
  end

  create_table "mailbox_drafts", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "drafted_by", null: false
    t.string "gmail_draft_id", null: false
    t.string "gmail_message_id"
    t.string "gmail_thread_id"
    t.string "mailbox_address", null: false
    t.string "recipients"
    t.string "subject"
    t.datetime "updated_at", null: false
    t.bigint "workspace_mailbox_id", null: false
    t.index ["mailbox_address"], name: "index_mailbox_drafts_on_mailbox_address"
    t.index ["workspace_mailbox_id"], name: "index_mailbox_drafts_on_workspace_mailbox_id"
  end

  create_table "model_rate_overrides", force: :cascade do |t|
    t.decimal "cache_creation_rate", precision: 12, scale: 4
    t.decimal "cache_read_rate", precision: 12, scale: 4
    t.datetime "created_at", null: false
    t.decimal "input_rate", precision: 12, scale: 4, null: false
    t.string "model", null: false
    t.decimal "output_rate", precision: 12, scale: 4, null: false
    t.datetime "updated_at", null: false
    t.index ["model"], name: "index_model_rate_overrides_on_model", unique: true
  end

  create_table "msgraph_connections", force: :cascade do |t|
    t.text "tenant_id", null: false
    t.string "tenant_key", null: false
    t.string "display_name", null: false
    t.string "connected_by"
    t.datetime "connected_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["connected_at"], name: "index_msgraph_connections_on_connected_at"
    t.index ["tenant_key"], name: "index_msgraph_connections_on_tenant_key", unique: true
  end

  create_table "news", force: :cascade do |t|
    t.datetime "archived_at"
    t.string "article_image_url"
    t.string "author"
    t.jsonb "callback_ideas", default: []
    t.datetime "concluded_at"
    t.datetime "created_at", null: false
    t.string "feeling"
    t.string "feeling_emoji"
    t.text "opinion"
    t.integer "position"
    t.string "primary_action"
    t.string "primary_person"
    t.string "primary_person_slug"
    t.string "primary_team"
    t.string "primary_team_slug"
    t.datetime "processed_at"
    t.datetime "published_at"
    t.datetime "refined_at"
    t.datetime "reviewed_at"
    t.string "secondary_person"
    t.string "secondary_person_slug"
    t.string "secondary_team"
    t.string "secondary_team_slug"
    t.string "slug", null: false
    t.string "stage", default: "new", null: false
    t.text "summary"
    t.string "title", null: false
    t.string "title_short"
    t.datetime "updated_at", null: false
    t.string "url"
    t.string "what_happened"
    t.string "x_post_id"
    t.string "x_post_url"
    t.index ["primary_person_slug"], name: "index_news_on_primary_person_slug"
    t.index ["primary_team_slug"], name: "index_news_on_primary_team_slug"
    t.index ["secondary_person_slug"], name: "index_news_on_secondary_person_slug"
    t.index ["secondary_team_slug"], name: "index_news_on_secondary_team_slug"
    t.index ["slug"], name: "index_news_on_slug", unique: true
    t.index ["stage", "position"], name: "index_news_on_stage_and_position"
    t.index ["stage"], name: "index_news_on_stage"
    t.check_constraint "stage::text = ANY (ARRAY['new'::character varying::text, 'reviewed'::character varying::text, 'processed'::character varying::text, 'refined'::character varying::text, 'concluded'::character varying::text, 'archived'::character varying::text])", name: "news_stage_known"
  end

  create_table "people", force: :cascade do |t|
    t.jsonb "aliases", default: []
    t.boolean "athlete", default: false
    t.string "avatar_url"
    t.boolean "coach", default: false
    t.datetime "created_at", null: false
    t.string "default_appearance_slug"
    t.string "disambiguator"
    t.string "email"
    t.string "facebook_url"
    t.string "first_name", null: false
    t.string "instagram_url"
    t.string "last_name", null: false
    t.string "linkedin_url"
    t.string "location"
    t.string "primary_vocation"
    t.string "slug", null: false
    t.datetime "updated_at", null: false
    t.jsonb "vocations", default: [], null: false
    t.string "website_url"
    t.string "x_url"
    t.index ["default_appearance_slug"], name: "index_people_on_default_appearance_slug"
    t.index ["email"], name: "index_people_on_email"
    t.index ["last_name", "first_name"], name: "index_people_on_last_name_and_first_name"
    t.index ["primary_vocation"], name: "index_people_on_primary_vocation"
    t.index ["slug"], name: "index_people_on_slug", unique: true
    t.index ["updated_at"], name: "index_people_on_updated_at"
  end

  create_table "person_jewelries", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "description", null: false
    t.string "image_url"
    t.string "kind", null: false
    t.string "name", null: false
    t.string "person_slug", null: false
    t.string "slug", null: false
    t.string "source"
    t.datetime "updated_at", null: false
    t.integer "year"
    t.index ["person_slug", "kind"], name: "index_person_jewelries_on_person_slug_and_kind"
    t.index ["slug"], name: "index_person_jewelries_on_slug", unique: true
  end

  create_table "pff_stats", force: :cascade do |t|
    t.string "athlete_slug", null: false
    t.datetime "created_at", null: false
    t.jsonb "data", default: {}, null: false
    t.integer "games_played"
    t.integer "pff_player_id"
    t.string "season_slug", null: false
    t.string "slug", null: false
    t.string "stat_type", null: false
    t.string "team_slug"
    t.datetime "updated_at", null: false
    t.index ["athlete_slug", "season_slug", "stat_type"], name: "idx_pff_stats_unique", unique: true
    t.index ["data"], name: "index_pff_stats_on_data", using: :gin
    t.index ["pff_player_id"], name: "index_pff_stats_on_pff_player_id"
    t.index ["slug"], name: "index_pff_stats_on_slug", unique: true
    t.index ["stat_type"], name: "index_pff_stats_on_stat_type"
  end

  create_table "pff_team_stats", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.jsonb "data", default: {}, null: false
    t.string "season_slug", null: false
    t.string "slug", null: false
    t.string "stat_type", null: false
    t.string "team_slug", null: false
    t.datetime "updated_at", null: false
    t.index ["data"], name: "index_pff_team_stats_on_data", using: :gin
    t.index ["slug"], name: "index_pff_team_stats_on_slug", unique: true
    t.index ["team_slug", "season_slug", "stat_type"], name: "idx_pff_team_stats_unique", unique: true
  end

  create_table "pokemons", force: :cascade do |t|
    t.integer "attack"
    t.string "avatar_fallback_url"
    t.string "avatar_url"
    t.jsonb "baby", default: [], null: false
    t.string "base"
    t.datetime "created_at", null: false
    t.integer "defense"
    t.integer "dex", null: false
    t.jsonb "evolution", default: [], null: false
    t.jsonb "evolution_genders", default: {}, null: false
    t.string "female_sprite_url"
    t.jsonb "gender_forms", default: {}, null: false
    t.integer "gender_rate"
    t.integer "generation", default: 1, null: false
    t.boolean "has_gender_differences", default: false, null: false
    t.integer "hp"
    t.string "name", null: false
    t.string "primary_type"
    t.string "shiny_avatar_fallback_url"
    t.string "shiny_avatar_url"
    t.string "shiny_female_sprite_url"
    t.string "shiny_sprite_url"
    t.string "slug", null: false
    t.integer "special_attack"
    t.integer "special_defense"
    t.integer "speed"
    t.string "sprite_url"
    t.string "types", default: [], null: false, array: true
    t.datetime "updated_at", null: false
    t.index ["dex"], name: "index_pokemons_on_dex"
    t.index ["slug"], name: "index_pokemons_on_slug", unique: true
  end

  create_table "quickbooks_connections", force: :cascade do |t|
    t.string "realm_id", null: false
    t.string "company_name"
    t.string "environment", null: false
    t.text "refresh_token", null: false
    t.datetime "refresh_token_expires_at"
    t.string "connected_by"
    t.datetime "connected_at", null: false
    t.datetime "last_refreshed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["connected_at"], name: "index_quickbooks_connections_on_connected_at"
    t.index ["realm_id"], name: "index_quickbooks_connections_on_realm_id", unique: true
  end

  create_table "quickbooks_invoice_requests", force: :cascade do |t|
    t.string "app_slug", null: false
    t.string "request_id", null: false
    t.string "realm_id", null: false
    t.string "customer_id", null: false
    t.decimal "amount", precision: 12, scale: 2, null: false
    t.decimal "percent", precision: 7, scale: 4
    t.decimal "contract_price", precision: 12, scale: 2
    t.string "description", null: false
    t.string "asked_by", null: false
    t.string "status", default: "asked", null: false
    t.integer "attempt", default: 0, null: false
    t.string "doc_number"
    t.jsonb "payload"
    t.datetime "claimed_until"
    t.string "qbo_invoice_id"
    t.string "customer_name"
    t.date "txn_date"
    t.decimal "total", precision: 12, scale: 2
    t.decimal "balance", precision: 12, scale: 2
    t.string "intuit_tid"
    t.string "error_message"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["app_slug", "request_id"], name: "index_quickbooks_invoice_requests_on_app_slug_and_request_id", unique: true
    t.index ["realm_id", "qbo_invoice_id"], name: "index_quickbooks_invoice_requests_on_invoice", unique: true, where: "(qbo_invoice_id IS NOT NULL)"
    t.check_constraint "status::text = ANY (ARRAY['asked'::character varying::text, 'sent'::character varying::text, 'created'::character varying::text, 'refused'::character varying::text])", name: "quickbooks_invoice_requests_status_known"
  end

  create_table "release_conductor_claims", force: :cascade do |t|
    t.datetime "acquired_at"
    t.datetime "claim_expires_at"
    t.string "claim_nonce"
    t.string "claimed_session"
    t.datetime "created_at", null: false
    t.string "holder_label"
    t.string "release_slug", null: false
    t.string "role", null: false
    t.datetime "updated_at", null: false
    t.string "holder_soul"
    t.index ["release_slug", "role"], name: "index_release_conductor_claims_on_release_slug_and_role", unique: true
  end

  create_table "release_events", force: :cascade do |t|
    t.string "actor"
    t.string "app"
    t.string "command"
    t.decimal "cost", precision: 10, scale: 4
    t.datetime "created_at", null: false
    t.string "idempotency_key"
    t.text "message"
    t.jsonb "metadata", default: {}, null: false
    t.string "model"
    t.datetime "occurred_at", null: false
    t.string "release_slug", null: false
    t.string "repo"
    t.string "sha"
    t.string "source"
    t.string "status", null: false
    t.string "step", null: false
    t.bigint "tokens_in"
    t.bigint "tokens_out"
    t.datetime "updated_at", null: false
    t.string "url"
    t.index ["release_slug", "idempotency_key"], name: "index_release_events_on_release_slug_and_idempotency_key", unique: true, where: "(idempotency_key IS NOT NULL)"
    t.index ["release_slug", "occurred_at"], name: "index_release_events_on_release_slug_and_occurred_at"
    t.index ["release_slug", "step", "status"], name: "index_release_events_on_release_slug_and_step_and_status"
    t.check_constraint "status::text = ANY (ARRAY['started'::character varying::text, 'completed'::character varying::text, 'failed'::character varying::text])", name: "release_events_status_known"
  end

  create_table "releases", force: :cascade do |t|
    t.datetime "abandoned_at"
    t.datetime "assembled_at"
    t.datetime "assembling_started_at"
    t.string "branch"
    t.datetime "confirmed_at"
    t.string "confirmed_by"
    t.datetime "confirming_started_at"
    t.datetime "created_at", null: false
    t.string "deployed_sha"
    t.integer "duration_cache_version", default: 1, null: false
    t.jsonb "duration_metrics", default: {}, null: false
    t.datetime "duration_metrics_cached_at"
    t.jsonb "metadata", default: {}, null: false
    t.datetime "prod_deploy_started_at"
    t.string "production_url"
    t.datetime "qa_deploy_started_at"
    t.datetime "qa_deployed_at"
    t.string "qa_url"
    t.datetime "shipped_at"
    t.string "slug", null: false
    t.jsonb "smoke_seal", default: {}, null: false
    t.jsonb "stage_averages", default: {}, null: false
    t.datetime "stage_averages_cached_at"
    t.integer "stage_averages_version", default: 0, null: false
    t.string "state", default: "assembling", null: false
    t.datetime "tested_at"
    t.datetime "testing_started_at"
    t.datetime "updated_at", null: false
    t.string "train", default: "hub", null: false
    t.index ["slug"], name: "index_releases_on_slug", unique: true
    t.index ["train"], name: "index_releases_single_active", unique: true, where: "((state)::text = ANY (ARRAY[('assembling'::character varying)::text, ('assembled'::character varying)::text]))"
    t.check_constraint "state::text = ANY (ARRAY['assembling'::character varying::text, 'assembled'::character varying::text, 'shipped'::character varying::text, 'abandoned'::character varying::text])", name: "releases_state_known"
  end

  create_table "report_deliveries", force: :cascade do |t|
    t.string "report_key", null: false
    t.string "idempotency_key", null: false
    t.bigint "discord_channel_id"
    t.string "guild_external_id"
    t.string "channel_external_id"
    t.string "message_external_id"
    t.string "status", null: false
    t.text "error"
    t.datetime "posted_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "posted_via"
    t.datetime "soul_bot_refused_at"
    t.index ["discord_channel_id"], name: "index_report_deliveries_on_discord_channel_id"
    t.index ["idempotency_key"], name: "index_report_deliveries_on_idempotency_key", unique: true
    t.index ["report_key", "created_at"], name: "index_report_deliveries_on_report_key_and_created_at"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying::text, 'posted'::character varying::text, 'not_configured'::character varying::text, 'disabled'::character varying::text, 'failed'::character varying::text])", name: "report_deliveries_status_known"
  end

  create_table "report_destinations", force: :cascade do |t|
    t.string "report_key", null: false
    t.bigint "discord_channel_id"
    t.boolean "enabled", default: true, null: false
    t.string "updated_by"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["discord_channel_id"], name: "index_report_destinations_on_discord_channel_id"
    t.index ["report_key"], name: "index_report_destinations_on_report_key", unique: true
  end

  create_table "review_pending_actions", force: :cascade do |t|
    t.string "action", default: "merge_to_accepted", null: false
    t.integer "attempts", default: 0, null: false
    t.string "authorized_by"
    t.string "base_branch", default: "accepted", null: false
    t.datetime "created_at", null: false
    t.datetime "executed_at"
    t.datetime "expires_at", null: false
    t.string "head_sha", null: false
    t.datetime "last_attempted_at"
    t.string "merge_method", default: "merge", null: false
    t.string "merge_sha"
    t.jsonb "metadata", default: {}, null: false
    t.text "outcome_reason"
    t.integer "pr_number", null: false
    t.string "pr_url"
    t.string "repo", null: false
    t.string "state", default: "pending", null: false
    t.string "task_slug", null: false
    t.datetime "updated_at", null: false
    t.string "verdict", null: false
    t.bigint "verdict_activity_id"
    t.datetime "verdict_recorded_at"
    t.index ["repo", "head_sha"], name: "index_review_pending_actions_on_repo_and_head_sha"
    t.index ["state", "expires_at"], name: "index_review_pending_actions_on_state_and_expires_at"
    t.index ["task_slug"], name: "index_review_pending_actions_on_live_task_slug", unique: true, where: "((state)::text = 'pending'::text)"
    t.index ["task_slug"], name: "index_review_pending_actions_on_task_slug"
    t.check_constraint "state::text = ANY (ARRAY['pending'::character varying::text, 'executed'::character varying::text, 'expired'::character varying::text, 'refused'::character varying::text, 'disarmed'::character varying::text])", name: "review_pending_actions_state_known"
  end

  create_table "roster_spots", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "depth", default: 1, null: false
    t.string "person_slug", null: false
    t.string "position", null: false
    t.bigint "roster_id", null: false
    t.string "side", null: false
    t.datetime "updated_at", null: false
    t.index ["person_slug"], name: "index_roster_spots_on_person_slug"
    t.index ["roster_id", "position", "depth"], name: "index_roster_spots_on_roster_id_and_position_and_depth", unique: true
    t.index ["roster_id"], name: "index_roster_spots_on_roster_id"
  end

  create_table "rosters", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "slate_slug", null: false
    t.string "slug", null: false
    t.string "team_slug", null: false
    t.datetime "updated_at", null: false
    t.index ["slate_slug"], name: "index_rosters_on_slate_slug"
    t.index ["slug"], name: "index_rosters_on_slug", unique: true
    t.index ["team_slug", "slate_slug"], name: "index_rosters_on_team_slug_and_slate_slug", unique: true
    t.index ["team_slug"], name: "index_rosters_on_team_slug"
  end

  create_table "seasons", force: :cascade do |t|
    t.boolean "active", default: false
    t.datetime "created_at", null: false
    t.string "league", null: false
    t.string "name", null: false
    t.string "slug", null: false
    t.string "sport", null: false
    t.datetime "updated_at", null: false
    t.integer "year", null: false
    t.index ["league", "active"], name: "index_seasons_on_league_and_active"
    t.index ["slug"], name: "index_seasons_on_slug", unique: true
    t.index ["year", "league"], name: "index_seasons_on_year_and_league", unique: true
  end

  create_table "session_mascots", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "gender"
    t.string "mascot_slug", null: false
    t.string "parent_session_id"
    t.string "session_id", null: false
    t.boolean "shiny", default: false, null: false
    t.datetime "updated_at", null: false
    t.index ["parent_session_id"], name: "index_session_mascots_on_parent_session_id"
    t.index ["session_id"], name: "index_session_mascots_on_session_id", unique: true
  end

  create_table "skill_assignments", force: :cascade do |t|
    t.string "agent_slug", null: false
    t.datetime "created_at", null: false
    t.string "skill_slug", null: false
    t.datetime "updated_at", null: false
    t.index ["agent_slug", "skill_slug"], name: "index_skill_assignments_on_agent_slug_and_skill_slug", unique: true
    t.index ["agent_slug"], name: "index_skill_assignments_on_agent_slug"
    t.index ["skill_slug"], name: "index_skill_assignments_on_skill_slug"
  end

  create_table "skills", force: :cascade do |t|
    t.string "category"
    t.jsonb "config", default: {}
    t.datetime "created_at", null: false
    t.text "description"
    t.string "name", null: false
    t.string "slug", null: false
    t.datetime "updated_at", null: false
    t.index ["category"], name: "index_skills_on_category"
    t.index ["slug"], name: "index_skills_on_slug", unique: true
  end

  create_table "slack_posts", force: :cascade do |t|
    t.string "channel_id", null: false
    t.string "thread_ts"
    t.string "ts"
    t.string "soul_slug"
    t.string "kind", null: false
    t.string "status", null: false
    t.string "reason"
    t.string "idempotency_key"
    t.bigint "agent_message_id"
    t.string "release_slug"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "medium", default: "slack", null: false
    t.index ["channel_id", "soul_slug", "created_at"], name: "index_slack_posts_on_channel_id_and_soul_slug_and_created_at"
    t.index ["channel_id", "thread_ts", "created_at"], name: "index_slack_posts_on_channel_id_and_thread_ts_and_created_at"
    t.index ["idempotency_key"], name: "index_slack_posts_on_idempotency_key", unique: true
    t.index ["release_slug"], name: "index_slack_posts_on_release_slug"
    t.check_constraint "kind::text = ANY (ARRAY['post'::character varying::text, 'reply'::character varying::text, 'release'::character varying::text])", name: "slack_posts_kind_known"
    t.check_constraint "medium::text = ANY (ARRAY['slack'::character varying::text, 'teams'::character varying::text])", name: "slack_posts_medium_known"
    t.check_constraint "status::text = ANY (ARRAY['sending'::character varying::text, 'posted'::character varying::text, 'suppressed'::character varying::text, 'failed'::character varying::text])", name: "slack_posts_status_known"
  end

  create_table "slates", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.date "ends_at"
    t.string "label", null: false
    t.string "season_slug", null: false
    t.integer "sequence", null: false
    t.string "slate_type", null: false
    t.string "slug", null: false
    t.date "starts_at"
    t.datetime "updated_at", null: false
    t.index ["season_slug", "sequence"], name: "index_slates_on_season_slug_and_sequence", unique: true
    t.index ["season_slug"], name: "index_slates_on_season_slug"
    t.index ["slug"], name: "index_slates_on_slug", unique: true
  end

  create_table "solid_cache_entries", force: :cascade do |t|
    t.integer "byte_size", null: false
    t.datetime "created_at", null: false
    t.binary "key", null: false
    t.bigint "key_hash", null: false
    t.binary "value", null: false
    t.index ["byte_size"], name: "index_solid_cache_entries_on_byte_size"
    t.index ["key_hash", "byte_size"], name: "index_solid_cache_entries_on_key_hash_and_byte_size"
    t.index ["key_hash"], name: "index_solid_cache_entries_on_key_hash", unique: true
  end

  create_table "solid_queue_blocked_executions", force: :cascade do |t|
    t.string "concurrency_key", null: false
    t.datetime "created_at", null: false
    t.datetime "expires_at", null: false
    t.bigint "job_id", null: false
    t.integer "priority", default: 0, null: false
    t.string "queue_name", null: false
    t.index ["concurrency_key", "priority", "job_id"], name: "index_solid_queue_blocked_executions_for_release"
    t.index ["expires_at", "concurrency_key"], name: "index_solid_queue_blocked_executions_for_maintenance"
    t.index ["job_id"], name: "index_solid_queue_blocked_executions_on_job_id", unique: true
  end

  create_table "solid_queue_claimed_executions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "job_id", null: false
    t.bigint "process_id"
    t.index ["job_id"], name: "index_solid_queue_claimed_executions_on_job_id", unique: true
    t.index ["process_id", "job_id"], name: "index_solid_queue_claimed_executions_on_process_id_and_job_id"
  end

  create_table "solid_queue_failed_executions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "error"
    t.bigint "job_id", null: false
    t.index ["job_id"], name: "index_solid_queue_failed_executions_on_job_id", unique: true
  end

  create_table "solid_queue_jobs", force: :cascade do |t|
    t.string "active_job_id"
    t.text "arguments"
    t.string "class_name", null: false
    t.string "concurrency_key"
    t.datetime "created_at", null: false
    t.datetime "finished_at"
    t.integer "priority", default: 0, null: false
    t.string "queue_name", null: false
    t.datetime "scheduled_at"
    t.datetime "updated_at", null: false
    t.index ["active_job_id"], name: "index_solid_queue_jobs_on_active_job_id"
    t.index ["class_name"], name: "index_solid_queue_jobs_on_class_name"
    t.index ["finished_at"], name: "index_solid_queue_jobs_on_finished_at"
    t.index ["queue_name", "finished_at"], name: "index_solid_queue_jobs_for_filtering"
    t.index ["scheduled_at", "finished_at"], name: "index_solid_queue_jobs_for_alerting"
  end

  create_table "solid_queue_pauses", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "queue_name", null: false
    t.index ["queue_name"], name: "index_solid_queue_pauses_on_queue_name", unique: true
  end

  create_table "solid_queue_processes", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "hostname"
    t.string "kind", null: false
    t.datetime "last_heartbeat_at", null: false
    t.text "metadata"
    t.string "name", null: false
    t.integer "pid", null: false
    t.bigint "supervisor_id"
    t.index ["last_heartbeat_at"], name: "index_solid_queue_processes_on_last_heartbeat_at"
    t.index ["name", "supervisor_id"], name: "index_solid_queue_processes_on_name_and_supervisor_id", unique: true
    t.index ["supervisor_id"], name: "index_solid_queue_processes_on_supervisor_id"
  end

  create_table "solid_queue_ready_executions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "job_id", null: false
    t.integer "priority", default: 0, null: false
    t.string "queue_name", null: false
    t.index ["job_id"], name: "index_solid_queue_ready_executions_on_job_id", unique: true
    t.index ["priority", "job_id"], name: "index_solid_queue_poll_all"
    t.index ["queue_name", "priority", "job_id"], name: "index_solid_queue_poll_by_queue"
  end

  create_table "solid_queue_recurring_executions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "job_id", null: false
    t.datetime "run_at", null: false
    t.string "task_key", null: false
    t.index ["job_id"], name: "index_solid_queue_recurring_executions_on_job_id", unique: true
    t.index ["task_key", "run_at"], name: "index_solid_queue_recurring_executions_on_task_key_and_run_at", unique: true
  end

  create_table "solid_queue_recurring_tasks", force: :cascade do |t|
    t.text "arguments"
    t.string "class_name"
    t.string "command", limit: 2048
    t.datetime "created_at", null: false
    t.text "description"
    t.string "key", null: false
    t.integer "priority", default: 0
    t.string "queue_name"
    t.string "schedule", null: false
    t.boolean "static", default: true, null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_solid_queue_recurring_tasks_on_key", unique: true
    t.index ["static"], name: "index_solid_queue_recurring_tasks_on_static"
  end

  create_table "solid_queue_scheduled_executions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "job_id", null: false
    t.integer "priority", default: 0, null: false
    t.string "queue_name", null: false
    t.datetime "scheduled_at", null: false
    t.index ["job_id"], name: "index_solid_queue_scheduled_executions_on_job_id", unique: true
    t.index ["scheduled_at", "priority", "job_id"], name: "index_solid_queue_dispatch_all"
  end

  create_table "solid_queue_semaphores", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "expires_at", null: false
    t.string "key", null: false
    t.datetime "updated_at", null: false
    t.integer "value", default: 1, null: false
    t.index ["expires_at"], name: "index_solid_queue_semaphores_on_expires_at"
    t.index ["key", "value"], name: "index_solid_queue_semaphores_on_key_and_value"
    t.index ["key"], name: "index_solid_queue_semaphores_on_key", unique: true
  end

  create_table "source_documents", force: :cascade do |t|
    t.jsonb "access", default: {}, null: false
    t.bigint "byte_size"
    t.string "checksum"
    t.datetime "created_at", null: false
    t.string "entity"
    t.string "external_id", null: false
    t.string "indexed_version"
    t.bigint "knowledge_source_id", null: false
    t.datetime "last_indexed_at"
    t.datetime "last_seen_at"
    t.jsonb "metadata", default: {}, null: false
    t.string "mime_type"
    t.string "owner_email"
    t.jsonb "parents", default: [], null: false
    t.datetime "remote_modified_at"
    t.string "remote_version"
    t.string "status", default: "active", null: false
    t.jsonb "tags", default: [], null: false
    t.string "title"
    t.datetime "updated_at", null: false
    t.string "web_url"
    t.index ["knowledge_source_id", "external_id"], name: "index_source_documents_on_knowledge_source_id_and_external_id", unique: true
    t.index ["knowledge_source_id", "status"], name: "index_source_documents_on_knowledge_source_id_and_status"
    t.index ["knowledge_source_id"], name: "index_source_documents_on_knowledge_source_id"
    t.check_constraint "status::text = ANY (ARRAY['active'::character varying::text, 'missing'::character varying::text])", name: "source_documents_status_known"
  end

  create_table "stack_clients", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "domain"
    t.jsonb "extra_software", default: [], null: false
    t.integer "google_users"
    t.jsonb "hosting", default: {}, null: false
    t.string "name", null: false
    t.text "notes"
    t.integer "position", default: 0, null: false
    t.string "resend_mode"
    t.string "slug", null: false
    t.string "tier", null: false
    t.datetime "updated_at", null: false
    t.index ["domain"], name: "index_stack_clients_on_domain"
    t.index ["slug"], name: "index_stack_clients_on_slug", unique: true
  end

  create_table "staged_emails", force: :cascade do |t|
    t.datetime "approved_at"
    t.bigint "broadcast_delivery_id"
    t.bigint "broadcast_id", null: false
    t.datetime "cancelled_at"
    t.bigint "contact_id", null: false
    t.datetime "created_at", null: false
    t.string "delivery_token"
    t.string "email"
    t.jsonb "merge_fields", default: {}, null: false
    t.datetime "queued_at"
    t.text "rendered_html"
    t.string "rendered_subject"
    t.text "rendered_text"
    t.datetime "scheduled_for"
    t.datetime "sent_at"
    t.string "skip_reason"
    t.datetime "staged_at"
    t.string "status", default: "staged", null: false
    t.datetime "updated_at", null: false
    t.index ["broadcast_delivery_id"], name: "index_staged_emails_on_broadcast_delivery_id"
    t.index ["broadcast_id", "contact_id"], name: "index_staged_emails_on_broadcast_id_and_contact_id", unique: true
    t.index ["broadcast_id", "status"], name: "index_staged_emails_on_broadcast_id_and_status"
    t.index ["broadcast_id"], name: "index_staged_emails_on_broadcast_id"
    t.index ["contact_id"], name: "index_staged_emails_on_contact_id"
    t.index ["delivery_token"], name: "index_staged_emails_on_delivery_token", unique: true, where: "(delivery_token IS NOT NULL)"
    t.check_constraint "status::text = ANY (ARRAY['staged'::character varying::text, 'approved'::character varying::text, 'sent'::character varying::text, 'cancelled'::character varying::text, 'skipped'::character varying::text])", name: "staged_emails_status_known"
  end

  create_table "studio_connections", force: :cascade do |t|
    t.string "provider", null: false
    t.string "account_key", null: false
    t.text "account_secret"
    t.string "label"
    t.text "access_token"
    t.text "refresh_token"
    t.datetime "access_expires_at"
    t.datetime "refresh_expires_at"
    t.json "metadata", default: {}, null: false
    t.string "connected_by"
    t.datetime "connected_at", null: false
    t.datetime "last_refreshed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["provider", "account_key"], name: "index_studio_connections_on_provider_and_account_key", unique: true
  end

  create_table "studio_email_deliveries", force: :cascade do |t|
    t.string "action", null: false
    t.jsonb "args", default: [], null: false
    t.datetime "created_at", null: false
    t.string "email_key", null: false
    t.text "error"
    t.jsonb "kwargs", default: {}, null: false
    t.string "mailer", null: false
    t.boolean "sent", default: false, null: false
    t.datetime "sent_at"
    t.string "to"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.string "provider_message_id"
    t.datetime "bounced_at"
    t.index ["created_at"], name: "index_studio_email_deliveries_on_created_at"
    t.index ["email_key"], name: "index_studio_email_deliveries_on_email_key"
    t.index ["provider_message_id"], name: "index_studio_email_deliveries_on_provider_message_id"
    t.index ["sent"], name: "index_studio_email_deliveries_on_sent"
    t.index ["user_id"], name: "index_studio_email_deliveries_on_user_id"
  end

  create_table "studio_email_settings", force: :cascade do |t|
    t.string "email_key", null: false
    t.integer "scrim_percent"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "header"
    t.string "header_fallback"
    t.string "subtext"
    t.string "logo_url"
    t.boolean "hide_logo", default: false, null: false
    t.string "subject"
    t.text "body"
    t.string "cta_text"
    t.string "cta_color"
    t.boolean "cta_enabled"
    t.string "discord_url"
    t.index ["email_key"], name: "index_studio_email_settings_on_email_key", unique: true
  end

  create_table "studio_enumerals", force: :cascade do |t|
    t.string "category", null: false
    t.string "color"
    t.datetime "created_at", null: false
    t.string "key", null: false
    t.string "label"
    t.jsonb "metadata", default: {}, null: false
    t.integer "position", default: 0, null: false
    t.integer "rank"
    t.datetime "updated_at", null: false
    t.index ["category", "key"], name: "index_studio_enumerals_on_category_and_key", unique: true
    t.index ["category", "position"], name: "index_studio_enumerals_on_category_and_position"
    t.index ["category", "rank"], name: "index_studio_enumerals_on_category_and_rank"
  end

  create_table "studio_geo_settings", force: :cascade do |t|
    t.string "app_name", null: false
    t.boolean "enabled", default: false, null: false
    t.jsonb "banned_countries", default: []
    t.jsonb "banned_subdivisions", default: []
    t.string "slug"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["app_name"], name: "index_studio_geo_settings_on_app_name", unique: true
    t.index ["slug"], name: "index_studio_geo_settings_on_slug", unique: true
    t.check_constraint "slug IS NOT NULL", name: "studio_geo_settings_slug_present"
  end

  create_table "studio_knowledge_docs", force: :cascade do |t|
    t.string "title", null: false
    t.string "entity", null: false
    t.string "path", default: "", null: false
    t.string "category"
    t.string "mime_type"
    t.date "document_date"
    t.string "status", default: "inbox", null: false
    t.jsonb "access", default: {}, null: false
    t.jsonb "tags", default: [], null: false
    t.text "summary"
    t.string "source_note"
    t.string "uploaded_by"
    t.string "s3_key"
    t.bigint "byte_size"
    t.bigint "superseded_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "expectation_id"
    t.string "recording_key"
    t.string "recording_mime_type"
    t.bigint "recording_byte_size"
    t.text "recording_source_url"
    t.index ["entity", "path"], name: "index_studio_knowledge_docs_on_entity_and_path"
    t.index ["entity", "status"], name: "index_studio_knowledge_docs_on_entity_and_status"
    t.index ["expectation_id"], name: "index_studio_knowledge_docs_on_expectation_id"
    t.index ["recording_key"], name: "index_studio_knowledge_docs_on_recording_key", unique: true
    t.index ["s3_key"], name: "index_studio_knowledge_docs_on_s3_key", unique: true
    t.index ["superseded_by_id"], name: "index_studio_knowledge_docs_on_superseded_by_id"
    t.check_constraint "status::text = ANY (ARRAY['inbox'::character varying::text, 'filed'::character varying::text, 'superseded'::character varying::text])", name: "studio_knowledge_docs_status_known"
  end

  create_table "studio_knowledge_expectations", force: :cascade do |t|
    t.string "entity", null: false
    t.string "title", null: false
    t.string "path", default: "", null: false
    t.string "category"
    t.string "cadence", default: "once", null: false
    t.date "start_on"
    t.string "source_note"
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["entity", "active"], name: "index_studio_knowledge_expectations_on_entity_and_active"
  end

  create_table "studio_links", force: :cascade do |t|
    t.datetime "consumed_at"
    t.datetime "created_at", null: false
    t.datetime "expires_at"
    t.string "kind", null: false
    t.bigint "linkable_id"
    t.string "linkable_type"
    t.jsonb "metadata", default: {}, null: false
    t.string "token", null: false
    t.datetime "updated_at", null: false
    t.index ["kind"], name: "index_studio_links_on_kind"
    t.index ["linkable_type", "linkable_id", "kind"], name: "idx_studio_links_owner_kind"
    t.index ["token"], name: "index_studio_links_on_token", unique: true
    t.check_constraint "kind::text = ANY (ARRAY['magic_link'::character varying::text, 'referral'::character varying::text, 'local_review'::character varying::text])", name: "studio_links_kind_known"
  end

  create_table "studio_site_identities", force: :cascade do |t|
    t.string "app_name", null: false
    t.string "title"
    t.text "description"
    t.string "slug"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["app_name"], name: "index_studio_site_identities_on_app_name", unique: true
    t.index ["slug"], name: "index_studio_site_identities_on_slug", unique: true
    t.check_constraint "slug IS NOT NULL", name: "studio_site_identities_slug_present"
  end

  create_table "studio_survey_responses", force: :cascade do |t|
    t.string "survey_slug", null: false
    t.string "survey_version"
    t.jsonb "answers", default: {}, null: false
    t.bigint "user_id"
    t.string "email_ref"
    t.string "session_token"
    t.string "user_agent_class"
    t.string "current_key"
    t.datetime "started_at", null: false
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email_ref"], name: "index_studio_survey_responses_on_email_ref"
    t.index ["survey_slug", "completed_at"], name: "index_studio_survey_responses_on_survey_slug_and_completed_at"
    t.index ["survey_slug", "session_token"], name: "index_studio_survey_responses_one_open_per_session", unique: true, where: "((completed_at IS NULL) AND (session_token IS NOT NULL))"
    t.index ["survey_slug", "user_id"], name: "index_studio_survey_responses_one_open_per_user", unique: true, where: "((completed_at IS NULL) AND (user_id IS NOT NULL))"
    t.index ["user_id"], name: "index_studio_survey_responses_on_user_id"
  end

  create_table "studio_user_sessions", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.boolean "admin", default: false, null: false
    t.datetime "started_at", null: false
    t.datetime "last_seen_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "sid"
    t.datetime "revoked_at"
    t.index ["last_seen_at"], name: "index_studio_user_sessions_on_last_seen_at"
    t.index ["sid"], name: "index_studio_user_sessions_on_sid"
    t.index ["user_id"], name: "index_studio_user_sessions_on_user_id"
  end

  create_table "task_events", force: :cascade do |t|
    t.string "actor"
    t.bigint "cache_creation_tokens"
    t.bigint "cache_read_tokens"
    t.decimal "cost", precision: 10, scale: 4
    t.datetime "created_at", null: false
    t.string "from_stage"
    t.string "kind", default: "transition", null: false
    t.jsonb "metadata", default: {}, null: false
    t.string "model"
    t.datetime "occurred_at", null: false
    t.integer "seconds_in_from"
    t.string "source"
    t.string "task_slug", null: false
    t.string "to_stage", null: false
    t.bigint "tokens_in"
    t.bigint "tokens_out"
    t.datetime "updated_at", null: false
    t.index ["task_slug", "kind"], name: "index_task_events_on_task_slug_and_kind"
    t.index ["task_slug", "occurred_at"], name: "index_task_events_on_task_slug_and_occurred_at"
  end

  create_table "task_grades", force: :cascade do |t|
    t.bigint "action_grade_id"
    t.datetime "created_at", null: false
    t.jsonb "facts", default: {}, null: false
    t.datetime "graded_at", null: false
    t.string "grader", default: "mason", null: false
    t.text "learning"
    t.string "note_activity_slug"
    t.string "task_slug", null: false
    t.jsonb "tripped", default: [], null: false
    t.datetime "updated_at", null: false
    t.string "verdict", null: false
    t.index ["task_slug"], name: "index_task_grades_on_task_slug", unique: true
    t.index ["verdict"], name: "index_task_grades_on_verdict"
  end

  create_table "task_review_claims", force: :cascade do |t|
    t.datetime "acquired_at"
    t.datetime "claim_expires_at"
    t.string "claim_nonce"
    t.string "claimed_session"
    t.datetime "created_at", null: false
    t.string "holder_agent"
    t.string "holder_label"
    t.string "task_slug", null: false
    t.datetime "updated_at", null: false
    t.index ["task_slug"], name: "index_task_review_claims_on_task_slug", unique: true
  end

  create_table "tasks", force: :cascade do |t|
    t.string "actual_size"
    t.string "agent_slug"
    t.string "approval_status"
    t.datetime "archived_at"
    t.datetime "assembled_at"
    t.string "block_kind"
    t.datetime "blocked_at"
    t.string "blocked_by"
    t.string "blocked_from"
    t.string "branch"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.jsonb "dependencies", default: [], null: false
    t.text "description"
    t.string "dev_size"
    t.string "epic_slug"
    t.datetime "g1_failed_at"
    t.datetime "g1_testing_finished_at"
    t.datetime "g1_testing_started_at"
    t.jsonb "gates", default: {}, null: false
    t.datetime "gates_cached_at"
    t.integer "gates_version", default: 0, null: false
    t.string "merged"
    t.jsonb "metadata", default: {}
    t.string "pm_size"
    t.string "po_size"
    t.integer "position"
    t.string "pr_url"
    t.integer "priority", default: 0
    t.string "release_slug"
    t.boolean "requires_migration", default: false, null: false
    t.jsonb "result", default: {}
    t.datetime "reviewed_at"
    t.string "session_id"
    t.string "slug", null: false
    t.string "stage", default: "designed", null: false
    t.datetime "started_at"
    t.datetime "submitted_at"
    t.jsonb "testing_phases", default: {}, null: false
    t.datetime "testing_phases_cached_at"
    t.integer "testing_phases_version", default: 0, null: false
    t.string "title", null: false
    t.datetime "updated_at", null: false
    t.index ["agent_slug"], name: "index_tasks_on_agent_slug"
    t.index ["approval_status"], name: "index_tasks_on_approval_status"
    t.index ["branch"], name: "index_tasks_on_branch"
    t.index ["epic_slug"], name: "index_tasks_on_epic_slug"
    t.index ["pr_url"], name: "index_tasks_on_pr_url"
    t.index ["priority"], name: "index_tasks_on_priority"
    t.index ["release_slug"], name: "index_tasks_on_release_slug"
    t.index ["requires_migration"], name: "index_tasks_on_requires_migration"
    t.index ["session_id"], name: "index_tasks_on_session_id"
    t.index ["slug"], name: "index_tasks_on_slug", unique: true
    t.index ["stage", "created_at"], name: "index_tasks_on_stage_and_created_at"
    t.index ["stage", "position"], name: "index_tasks_on_stage_and_position"
    t.index ["stage"], name: "index_tasks_on_stage"
    t.check_constraint "approval_status::text = ANY (ARRAY['waiting'::character varying::text, 'approved'::character varying::text, 'changes_requested'::character varying::text, 'none'::character varying::text])", name: "tasks_approval_status_known"
    t.check_constraint "block_kind::text = ANY (ARRAY['environment'::character varying::text, 'rework'::character varying::text, 'dependency'::character varying::text])", name: "tasks_block_kind_known"
    t.check_constraint "merged::text = ANY (ARRAY['accepted'::character varying::text, 'release'::character varying::text, 'main'::character varying::text])", name: "tasks_merged_known"
    t.check_constraint "stage::text = ANY (ARRAY['designed'::character varying::text, 'building'::character varying::text, 'submitted'::character varying::text, 'reviewed'::character varying::text, 'assembled'::character varying::text, 'shipped'::character varying::text, 'archived'::character varying::text])", name: "tasks_stage_known"
  end

  create_table "team_rankings", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "rank", null: false
    t.string "rank_type", null: false
    t.decimal "score", precision: 10, scale: 2
    t.string "season_slug", null: false
    t.string "slug", null: false
    t.string "team_slug", null: false
    t.datetime "updated_at", null: false
    t.integer "week"
    t.index ["season_slug"], name: "index_team_rankings_on_season_slug"
    t.index ["slug"], name: "index_team_rankings_on_slug", unique: true
    t.index ["team_slug", "rank_type", "season_slug", "week"], name: "idx_team_rankings_unique_with_week", unique: true, where: "(week IS NOT NULL)"
    t.index ["team_slug", "rank_type", "season_slug"], name: "idx_team_rankings_unique_preseason", unique: true, where: "(week IS NULL)"
    t.index ["team_slug"], name: "index_team_rankings_on_team_slug"
  end

  create_table "teams", force: :cascade do |t|
    t.string "coaches_url"
    t.string "color_primary"
    t.string "color_secondary"
    t.boolean "color_text_light", default: false
    t.string "conference"
    t.datetime "created_at", null: false
    t.string "division"
    t.string "emoji"
    t.string "hashtag"
    t.string "hashtag2"
    t.string "home_arena_slug"
    t.string "league"
    t.string "location"
    t.string "mascot"
    t.string "name", null: false
    t.jsonb "rivals", default: []
    t.string "short_name"
    t.string "slug", null: false
    t.string "sport"
    t.string "team_website"
    t.datetime "updated_at", null: false
    t.string "x_handle"
    t.index ["home_arena_slug"], name: "index_teams_on_home_arena_slug"
    t.index ["slug"], name: "index_teams_on_slug", unique: true
    t.index ["sport", "league"], name: "index_teams_on_sport_and_league"
    t.index ["updated_at"], name: "index_teams_on_updated_at"
  end

  create_table "teams_conversations", force: :cascade do |t|
    t.string "conversation_id", null: false
    t.string "conversation_type"
    t.string "service_url", null: false
    t.string "tenant_id"
    t.string "team_id"
    t.string "team_name"
    t.string "name"
    t.string "bot_id"
    t.string "installed_by_aad_object_id"
    t.string "status", default: "installed", null: false
    t.datetime "last_activity_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["conversation_id"], name: "index_teams_conversations_on_conversation_id", unique: true
    t.index ["team_id"], name: "index_teams_conversations_on_team_id"
    t.check_constraint "status::text = ANY (ARRAY['installed'::character varying::text, 'removed'::character varying::text])", name: "teams_conversations_status_known"
  end

  create_table "theme_settings", force: :cascade do |t|
    t.string "accent1"
    t.string "accent2"
    t.string "app_name", null: false
    t.datetime "created_at", null: false
    t.string "danger"
    t.string "dark"
    t.string "light"
    t.string "primary"
    t.string "slug"
    t.datetime "updated_at", null: false
    t.string "warning"
    t.index ["app_name"], name: "index_theme_settings_on_app_name", unique: true
    t.index ["slug"], name: "index_theme_settings_on_slug", unique: true
    t.check_constraint "slug IS NOT NULL", name: "theme_settings_slug_present"
  end

  create_table "tiktok_connections", force: :cascade do |t|
    t.string "open_id", null: false
    t.text "refresh_token", null: false
    t.string "scope"
    t.string "display_name"
    t.string "connected_by"
    t.datetime "connected_at", null: false
    t.datetime "refreshed_at"
    t.datetime "refresh_expires_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["connected_at"], name: "index_tiktok_connections_on_connected_at"
    t.index ["open_id"], name: "index_tiktok_connections_on_open_id", unique: true
  end

  create_table "tiktok_drafts", force: :cascade do |t|
    t.bigint "byte_size"
    t.text "caption", null: false
    t.integer "chunk_count"
    t.string "clip_slug", null: false
    t.datetime "created_at", null: false
    t.text "error"
    t.jsonb "facts", default: {}, null: false
    t.string "fail_reason"
    t.datetime "finished_at"
    t.datetime "polled_at"
    t.string "publish_id"
    t.string "requested_by"
    t.string "state", default: "queued", null: false
    t.string "tiktok_status"
    t.datetime "updated_at", null: false
    t.datetime "uploaded_at"
    t.integer "version_number", null: false
    t.string "version_object_key", null: false
    t.index ["clip_slug", "created_at"], name: "index_tiktok_drafts_on_clip_slug_and_created_at"
    t.index ["publish_id"], name: "index_tiktok_drafts_on_publish_id", unique: true, where: "(publish_id IS NOT NULL)"
    t.index ["state"], name: "index_tiktok_drafts_on_state"
    t.check_constraint "state::text = ANY (ARRAY['queued'::character varying::text, 'uploading'::character varying::text, 'processing'::character varying::text, 'unknown'::character varying::text, 'delivered'::character varying::text, 'failed'::character varying::text])", name: "tiktok_drafts_state_known"
  end

  create_table "tool_root_keys", force: :cascade do |t|
    t.string "soul", null: false
    t.string "key_digest", null: false
    t.datetime "rotated_at"
    t.datetime "revoked_at"
    t.string "revoked_by"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key_digest"], name: "index_tool_root_keys_on_key_digest", unique: true
    t.index ["soul", "revoked_at"], name: "index_tool_root_keys_on_soul_and_revoked_at"
  end

  create_table "tool_session_uses", force: :cascade do |t|
    t.string "agent_session_slug"
    t.string "app"
    t.string "endpoint"
    t.string "outcome", null: false
    t.datetime "created_at", null: false
    t.index ["agent_session_slug", "created_at"], name: "index_tool_session_uses_on_agent_session_slug_and_created_at"
  end

  create_table "tracked_github_builder_repos", force: :cascade do |t|
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.string "repo_category"
    t.string "repo_full_name", null: false
    t.bigint "tracked_github_builder_id", null: false
    t.datetime "updated_at", null: false
    t.index ["repo_full_name"], name: "index_tracked_github_builder_repos_on_repo_full_name"
    t.index ["tracked_github_builder_id", "repo_full_name"], name: "index_builder_repos_on_builder_and_repo", unique: true
    t.index ["tracked_github_builder_id"], name: "index_builder_repos_on_builder_id"
  end

  create_table "tracked_github_builders", force: :cascade do |t|
    t.boolean "active", default: true, null: false
    t.string "category"
    t.string "cohort", null: false
    t.datetime "created_at", null: false
    t.string "display_name"
    t.string "github_login", null: false
    t.text "notes"
    t.datetime "updated_at", null: false
    t.index ["cohort", "active"], name: "index_tracked_github_builders_on_cohort_and_active"
    t.index ["github_login"], name: "index_tracked_github_builders_on_github_login", unique: true
  end

  create_table "triage_findings", force: :cascade do |t|
    t.text "body"
    t.datetime "created_at", null: false
    t.string "prior_art", default: "unknown", null: false
    t.text "prior_art_note"
    t.string "promoted_task_slug"
    t.string "repo"
    t.datetime "resolved_at"
    t.string "slug", null: false
    t.string "source"
    t.string "status", default: "open", null: false
    t.string "title", null: false
    t.datetime "updated_at", null: false
    t.string "resolution"
    t.text "resolution_note"
    t.index ["slug"], name: "index_triage_findings_on_slug", unique: true
    t.index ["status"], name: "index_triage_findings_on_status"
    t.check_constraint "prior_art::text = ANY (ARRAY['unknown'::character varying::text, 'none'::character varying::text, 'found'::character varying::text])", name: "triage_findings_prior_art_known"
    t.check_constraint "status::text = ANY (ARRAY['open'::character varying::text, 'promoted'::character varying::text, 'dismissed'::character varying::text])", name: "triage_findings_status_known"
  end

  create_table "usages", force: :cascade do |t|
    t.string "agent_slug"
    t.integer "api_calls", default: 0
    t.decimal "cost", precision: 10, scale: 4, default: "0.0"
    t.datetime "created_at", null: false
    t.jsonb "metadata", default: {}
    t.string "model"
    t.date "period_date", null: false
    t.string "period_type", null: false
    t.string "slug"
    t.integer "tasks_completed", default: 0
    t.integer "tasks_failed", default: 0
    t.bigint "tokens_in", default: 0
    t.bigint "tokens_out", default: 0
    t.datetime "updated_at", null: false
    t.index ["agent_slug", "period_date", "period_type", "model"], name: "idx_usages_unique", unique: true
    t.index ["agent_slug"], name: "index_usages_on_agent_slug"
    t.index ["slug"], name: "index_usages_on_slug", unique: true
  end

  create_table "users", force: :cascade do |t|
    t.integer "birth_day"
    t.integer "birth_month"
    t.integer "birth_year"
    t.datetime "created_at", null: false
    t.string "email"
    t.datetime "email_verified_at"
    t.string "first_name"
    t.jsonb "ip_locations", default: [], null: false
    t.datetime "joined_email_list_at"
    t.string "last_name"
    t.datetime "left_email_list_at"
    t.string "name"
    t.string "password_digest"
    t.string "provider"
    t.string "role", default: "viewer", null: false
    t.string "session_token"
    t.string "slug"
    t.string "uid"
    t.datetime "updated_at", null: false
    t.jsonb "voice_embedding"
    t.string "voice_embedding_model"
    t.datetime "voice_embedding_updated_at"
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["provider", "uid"], name: "index_users_on_provider_and_uid", unique: true, where: "(provider IS NOT NULL)"
    t.index ["slug"], name: "index_users_on_slug", unique: true
    t.check_constraint "role::text = ANY (ARRAY['viewer'::character varying::text, 'admin'::character varying::text])", name: "users_role_known"
  end

  create_table "video_artists", force: :cascade do |t|
    t.string "artist_slug", null: false
    t.datetime "created_at", null: false
    t.string "video_slug", null: false
    t.integer "position", default: 1, null: false
    t.string "role", null: false
    t.datetime "updated_at", null: false
    t.index ["artist_slug"], name: "index_video_artists_on_artist_slug"
    t.index ["video_slug", "artist_slug"], name: "index_video_artists_on_video_slug_and_artist_slug", unique: true
  end

  create_table "video_chunk_takes", force: :cascade do |t|
    t.bigint "byte_size", null: false
    t.integer "chunk_ordinal", null: false
    t.datetime "created_at", null: false
    t.datetime "current_since", null: false
    t.integer "end_ms", null: false
    t.string "video_slug", null: false
    t.integer "number", null: false
    t.string "object_key", null: false
    t.string "original_filename"
    t.integer "start_ms", null: false
    t.datetime "updated_at", null: false
    t.index ["object_key"], name: "index_video_chunk_takes_on_object_key", unique: true
    t.index ["video_slug", "chunk_ordinal", "number"], name: "index_video_chunk_takes_on_video_chunk_and_number", unique: true
  end

  create_table "video_clips", force: :cascade do |t|
    t.string "cast_shape", null: false
    t.datetime "created_at", null: false
    t.integer "end_ms", null: false
    t.string "kind", default: "candidate", null: false
    t.string "video_slug", null: false
    t.string "object_key", null: false
    t.integer "ordinal", null: false
    t.jsonb "performer_ordinals", default: [], null: false
    t.text "prompt", null: false
    t.jsonb "reference_frames", default: [], null: false
    t.string "regenerate_note"
    t.datetime "regenerate_requested_at"
    t.string "seam"
    t.integer "seam_ms"
    t.integer "start_ms", null: false
    t.string "status", default: "proposed", null: false
    t.integer "target_performer"
    t.datetime "updated_at", null: false
    t.index ["video_slug", "kind", "ordinal"], name: "index_video_clips_on_video_slug_and_kind_and_ordinal", unique: true
    t.check_constraint "status::text = ANY (ARRAY['proposed'::character varying::text, 'approved'::character varying::text, 'rejected'::character varying::text])", name: "video_clips_status_known"
  end

  create_table "video_performers", force: :cascade do |t|
    t.string "artist_slug"
    t.text "confidence_note"
    t.datetime "created_at", null: false
    t.boolean "extra", default: false, null: false
    t.string "label", null: false
    t.string "video_slug", null: false
    t.integer "ordinal", null: false
    t.string "recast_appearance_slug"
    t.boolean "recast_keep", default: false, null: false
    t.string "recast_person_slug"
    t.jsonb "sightings", default: [], null: false
    t.jsonb "still_object_keys", default: [], null: false
    t.datetime "updated_at", null: false
    t.index ["artist_slug"], name: "index_video_performers_on_artist_slug"
    t.index ["recast_appearance_slug"], name: "index_video_performers_on_recast_appearance_slug"
    t.index ["recast_person_slug"], name: "index_video_performers_on_recast_person_slug"
    t.index ["video_slug", "ordinal"], name: "index_video_performers_on_video_slug_and_ordinal", unique: true
  end

  create_table "video_stitches", force: :cascade do |t|
    t.string "alt_video_slug", null: false
    t.bigint "byte_size"
    t.datetime "created_at", null: false
    t.integer "duration_ms"
    t.string "failure_reason"
    t.datetime "finished_at"
    t.string "frame_rate"
    t.integer "height"
    t.string "video_slug", null: false
    t.integer "number", null: false
    t.string "object_key", null: false
    t.datetime "started_at"
    t.string "state", default: "requested", null: false
    t.jsonb "takes", default: [], null: false
    t.datetime "updated_at", null: false
    t.jsonb "warnings", default: [], null: false
    t.integer "width"
    t.index ["alt_video_slug", "number"], name: "index_video_stitches_on_alt_video_slug_and_number", unique: true
    t.index ["object_key"], name: "index_video_stitches_on_object_key", unique: true
    t.check_constraint "state::text = ANY (ARRAY['requested'::character varying::text, 'running'::character varying::text, 'done'::character varying::text, 'failed'::character varying::text])", name: "video_stitches_state_known"
  end

  create_table "videos", force: :cascade do |t|
    t.jsonb "caption_timing", default: {"cues"=>[], "sections"=>[]}, null: false
    t.integer "chunk_ms"
    t.integer "chunk_overlap_ms"
    t.datetime "created_at", null: false
    t.integer "duration_ms"
    t.string "info_object_key"
    t.string "kind", default: "music_video", null: false
    t.string "platform", null: false
    t.string "slug", null: false
    t.string "source_id", null: false
    t.string "source_object_key", null: false
    t.string "source_url", null: false
    t.string "stage", default: "digested", null: false
    t.string "title", null: false
    t.jsonb "unresolved_credits", default: [], null: false
    t.datetime "updated_at", null: false
    t.index ["platform", "source_id"], name: "index_videos_on_platform_and_source_id", unique: true
    t.index ["slug"], name: "index_videos_on_slug", unique: true
    t.check_constraint "stage::text = ANY (ARRAY['digested'::character varying::text, 'cast_confirmed'::character varying::text, 'clips_ready'::character varying::text])", name: "videos_stage_known"
  end

  create_table "work_item_events", force: :cascade do |t|
    t.bigint "work_item_id", null: false
    t.string "kind", null: false
    t.string "actor"
    t.jsonb "detail", default: {}, null: false
    t.datetime "created_at", null: false
    t.index ["work_item_id", "id"], name: "index_work_item_events_on_work_item_id_and_id"
  end

  create_table "work_items", force: :cascade do |t|
    t.string "kind", null: false
    t.string "app", null: false
    t.string "pointer"
    t.string "unique_key", null: false
    t.string "schedule"
    t.string "requested_by", null: false
    t.string "status", default: "queued", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "run_after", null: false
    t.datetime "expires_at"
    t.integer "attempts", default: 0, null: false
    t.integer "refunds", default: 0, null: false
    t.string "claimed_by"
    t.datetime "claimed_at"
    t.datetime "lease_expires_at"
    t.string "claim_digest"
    t.jsonb "result", default: {}, null: false
    t.datetime "finished_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["kind", "app", "created_at"], name: "index_work_items_on_kind_and_app_and_created_at"
    t.index ["kind", "unique_key"], name: "index_work_items_on_kind_and_unique_key", unique: true
    t.index ["priority", "run_after", "id"], name: "index_work_items_open", order: { priority: :desc }, where: "((status)::text = ANY (ARRAY[('queued'::character varying)::text, ('claimed'::character varying)::text]))"
    t.index ["status", "finished_at"], name: "index_work_items_on_status_and_finished_at"
    t.check_constraint "status::text = ANY (ARRAY['queued'::character varying::text, 'claimed'::character varying::text, 'done'::character varying::text, 'skipped'::character varying::text, 'dead'::character varying::text, 'dropped'::character varying::text])", name: "work_items_status_known"
  end

  create_table "workspace_accounts", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "delegation_verified_at"
    t.string "domain", null: false
    t.string "entity"
    t.string "last_check_error"
    t.string "name"
    t.text "notes"
    t.jsonb "scopes", default: [], null: false
    t.string "status", default: "pending", null: false
    t.string "subject", null: false
    t.datetime "updated_at", null: false
    t.string "folder_user_email"
    t.index ["domain"], name: "index_workspace_accounts_on_domain", unique: true
    t.index ["subject"], name: "index_workspace_accounts_on_subject", unique: true
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying::text, 'active'::character varying::text, 'revoked'::character varying::text, 'severed'::character varying::text])", name: "workspace_accounts_status_known"
  end

  create_table "workspace_mailboxes", force: :cascade do |t|
    t.string "address", null: false
    t.datetime "created_at", null: false
    t.string "last_check_error"
    t.text "notes"
    t.text "signature"
    t.string "status", default: "pending", null: false
    t.datetime "updated_at", null: false
    t.datetime "verified_at"
    t.bigint "workspace_account_id", null: false
    t.index ["address"], name: "index_workspace_mailboxes_on_address", unique: true
    t.index ["workspace_account_id"], name: "index_workspace_mailboxes_on_workspace_account_id"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying::text, 'active'::character varying::text, 'revoked'::character varying::text])", name: "workspace_mailboxes_status_known"
  end

  add_foreign_key "action_grades", "activities", column: "source_activity_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "action_grades", "agent_actions"
  add_foreign_key "action_grades", "agent_activities", on_delete: :nullify
  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "activities", "agents", column: "agent_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "activities", "tasks", column: "task_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "agent_actions", "agent_activities", on_delete: :nullify
  add_foreign_key "agent_actions", "tasks", column: "task_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "agent_activities", "tasks", column: "task_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "agent_login_requests", "agent_sessions", column: "agent_session_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "agent_message_events", "agent_messages", on_delete: :cascade
  add_foreign_key "agent_messages", "agent_people", column: "person_id", on_delete: :nullify
  add_foreign_key "agent_people", "users", on_delete: :nullify
  add_foreign_key "agent_person_identities", "agent_people", on_delete: :cascade
  add_foreign_key "agent_person_notes", "agent_messages", column: "source_message_id", on_delete: :nullify
  add_foreign_key "agent_person_notes", "agent_people", on_delete: :cascade
  add_foreign_key "agent_proposals", "agent_messages", column: "confirm_message_id", on_delete: :nullify
  add_foreign_key "agent_proposals", "agent_messages", column: "source_message_id", on_delete: :nullify
  add_foreign_key "agent_proposals", "agent_people", column: "person_id", on_delete: :nullify
  add_foreign_key "agent_sessions", "tasks", column: "task_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "agent_sessions", "tool_root_keys", on_delete: :nullify
  add_foreign_key "agent_setup_steps", "agent_setups", on_delete: :cascade
  add_foreign_key "agent_setups", "agents", column: "agent_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "alt_video_clip_versions", "alt_video_clips"
  add_foreign_key "alt_video_clips", "alt_videos", column: "alt_video_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "alt_videos", "videos", column: "video_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "app_ctos", "apps", column: "app_slug", primary_key: "slug", on_update: :cascade, on_delete: :cascade
  add_foreign_key "app_memberships", "apps", column: "app_slug", primary_key: "slug", on_update: :cascade, on_delete: :cascade
  add_foreign_key "app_memberships", "users", column: "user_slug", primary_key: "slug", on_update: :cascade, on_delete: :cascade
  add_foreign_key "app_preview_versions", "apps", column: "app_slug", primary_key: "slug", on_update: :cascade, on_delete: :cascade
  add_foreign_key "app_requests", "tasks", column: "task_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "app_requests", "users"
  add_foreign_key "appearance_reference_photos", "appearances", column: "appearance_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "appearance_uniform_photos", "appearances", column: "appearance_slug", primary_key: "slug", on_update: :cascade, on_delete: :cascade
  add_foreign_key "appearances", "appearances", column: "base_appearance_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "appearances", "body_archetypes", column: "body_archetype_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "appearances", "characters", column: "character_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "appearances", "people", column: "person_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "appearances", "videos", column: "video_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "artifact_subjects", "appearances", column: "appearance_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "artifact_subjects", "artifacts", column: "artifact_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "artifact_subjects", "characters", column: "character_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "artifact_subjects", "people", column: "person_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "artifacts", "email_image_briefs", column: "brief_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "artist_aliases", "artists", column: "artist_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "artist_memberships", "artists", column: "group_artist_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "artist_memberships", "artists", column: "member_artist_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "artists", "people", column: "person_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "athlete_grades", "athletes", column: "athlete_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "athlete_grades", "seasons", column: "season_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "athletes", "people", column: "person_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "book_entries", "book_statements", on_delete: :cascade
  add_foreign_key "brand_kit_apps", "apps", column: "app_slug", primary_key: "slug", on_update: :cascade, on_delete: :cascade
  add_foreign_key "broadcast_deliveries", "broadcasts"
  add_foreign_key "broadcast_deliveries", "contacts"
  add_foreign_key "builders", "people"
  add_foreign_key "characters", "appearances", column: "default_appearance_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "coach_rankings", "coaches", column: "coach_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "coach_rankings", "seasons", column: "season_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "coaches", "people", column: "person_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "coaches", "teams", column: "team_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "contents", "news", column: "source_news_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "contracts", "people", column: "person_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "contracts", "teams", column: "team_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "credential_records", "credential_vaults", column: "credential_vault_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "depth_chart_entries", "depth_charts", column: "depth_chart_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "depth_chart_entries", "people", column: "person_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "depth_charts", "teams", column: "team_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "desk_records", "apps", column: "app_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "desk_records", "tasks", column: "task_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "dream_approvals", "users", column: "approved_by_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "dream_grades", "tasks", column: "task_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "dream_retirements", "dream_swaps", on_delete: :nullify
  add_foreign_key "dream_retirements", "users", column: "retired_by_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "dream_swaps", "tasks", column: "task_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "dream_swaps", "users", column: "approved_by_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "email_events", "broadcast_deliveries"
  add_foreign_key "email_image_briefs", "artifacts", column: "approved_artifact_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "facts", "agent_sessions", column: "recorded_by_session_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "facts", "facts", column: "superseded_by_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "form_threads", "agent_messages", column: "source_message_id"
  add_foreign_key "form_threads", "agent_people", column: "person_id"
  add_foreign_key "games", "slates", column: "slate_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "games", "teams", column: "away_team_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "games", "teams", column: "home_team_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "github_builder_commit_range_caches", "github_commit_ranges"
  add_foreign_key "github_builder_commit_range_caches", "tracked_github_builders"
  add_foreign_key "google_connections", "users", on_delete: :cascade
  add_foreign_key "google_drive_picks", "google_connections", on_delete: :cascade
  add_foreign_key "knowledge_sources", "workspace_accounts"
  add_foreign_key "mailbox_drafts", "workspace_mailboxes"
  add_foreign_key "news", "people", column: "primary_person_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "news", "people", column: "secondary_person_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "news", "teams", column: "primary_team_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "news", "teams", column: "secondary_team_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "people", "appearances", column: "default_appearance_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "person_jewelries", "people", column: "person_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "pff_stats", "athletes", column: "athlete_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "pff_stats", "seasons", column: "season_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "pff_team_stats", "seasons", column: "season_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "pff_team_stats", "teams", column: "team_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "release_events", "releases", column: "release_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "report_deliveries", "discord_channels", on_delete: :nullify
  add_foreign_key "report_destinations", "discord_channels", on_delete: :nullify
  add_foreign_key "review_pending_actions", "tasks", column: "task_slug", primary_key: "slug", on_update: :cascade, on_delete: :cascade
  add_foreign_key "roster_spots", "people", column: "person_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "roster_spots", "rosters"
  add_foreign_key "rosters", "slates", column: "slate_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "rosters", "teams", column: "team_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "skill_assignments", "agents", column: "agent_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "skill_assignments", "skills", column: "skill_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "slack_posts", "releases", column: "release_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "slates", "seasons", column: "season_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "solid_queue_blocked_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_claimed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_failed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_ready_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_recurring_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_scheduled_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "source_documents", "knowledge_sources"
  add_foreign_key "staged_emails", "broadcast_deliveries", on_delete: :nullify
  add_foreign_key "staged_emails", "broadcasts"
  add_foreign_key "staged_emails", "contacts"
  add_foreign_key "studio_email_deliveries", "users"
  add_foreign_key "task_events", "tasks", column: "task_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "task_grades", "activities", column: "note_activity_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "task_grades", "tasks", column: "task_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "task_review_claims", "tasks", column: "task_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "tasks", "agents", column: "agent_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "tasks", "releases", column: "release_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "team_rankings", "seasons", column: "season_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "team_rankings", "teams", column: "team_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "teams", "arenas", column: "home_arena_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "tiktok_drafts", "alt_video_clips", column: "clip_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "tool_session_uses", "agent_sessions", column: "agent_session_slug", primary_key: "slug", on_update: :cascade, on_delete: :cascade
  add_foreign_key "tracked_github_builder_repos", "tracked_github_builders"
  add_foreign_key "triage_findings", "tasks", column: "promoted_task_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "usages", "agents", column: "agent_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "video_artists", "artists", column: "artist_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "video_artists", "videos", column: "video_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "video_chunk_takes", "videos", column: "video_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "video_clips", "videos", column: "video_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "video_performers", "appearances", column: "recast_appearance_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "video_performers", "artists", column: "artist_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "video_performers", "people", column: "recast_person_slug", primary_key: "slug", on_update: :cascade, on_delete: :nullify
  add_foreign_key "video_performers", "videos", column: "video_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "video_stitches", "alt_videos", column: "alt_video_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "video_stitches", "videos", column: "video_slug", primary_key: "slug", on_update: :cascade
  add_foreign_key "work_item_events", "work_items", on_delete: :cascade
  add_foreign_key "workspace_mailboxes", "workspace_accounts"
end
