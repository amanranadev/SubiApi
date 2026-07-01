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

ActiveRecord::Schema[8.0].define(version: 2026_07_01_120000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"
  enable_extension "pgcrypto"

  create_table "active_storage_attachments", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.uuid "record_id", null: false
    t.uuid "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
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

  create_table "active_storage_variant_records", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "agents", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.string "agent_name"
    t.string "brokerage_name"
    t.string "name_of_team"
    t.string "managing_broker_name"
    t.string "managing_broker_phone"
    t.string "phone"
    t.string "email"
    t.string "website"
    t.string "license"
    t.text "socials"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_agents_on_email"
    t.index ["license"], name: "index_agents_on_license"
    t.index ["user_id"], name: "index_agents_on_user_id"
  end

  create_table "cadet_templates", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.string "name", null: false
    t.string "source_url", default: "", null: false
    t.string "source_tape_id"
    t.string "subi_transaction_id"
    t.jsonb "actions", default: [], null: false
    t.jsonb "schema_fields", default: [], null: false
    t.jsonb "latest_values", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id", "updated_at"], name: "index_cadet_templates_on_user_id_and_updated_at"
    t.index ["user_id"], name: "index_cadet_templates_on_user_id"
  end

  create_table "checklist_tasks", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "checklist_id", null: false
    t.string "name", null: false
    t.integer "days_offset", default: 0, null: false
    t.integer "priority", default: 1, null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["checklist_id", "position"], name: "index_checklist_tasks_on_checklist_id_and_position"
    t.index ["checklist_id"], name: "index_checklist_tasks_on_checklist_id"
  end

  create_table "checklists", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "name", null: false
    t.text "description"
    t.boolean "is_global", default: false, null: false
    t.uuid "user_id"
    t.uuid "team_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["is_global"], name: "index_checklists_on_is_global"
    t.index ["team_id"], name: "index_checklists_on_team_id"
    t.index ["user_id"], name: "index_checklists_on_user_id"
  end

  create_table "clients", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "name", null: false
    t.string "address", null: false
    t.string "city", null: false
    t.string "email", null: false
    t.string "phone", null: false
    t.string "state", null: false
    t.string "zip_code", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "user_id", null: false
    t.uuid "team_id"
    t.index ["email", "team_id"], name: "index_clients_on_email_and_team_id", unique: true
    t.index ["team_id"], name: "index_clients_on_team_id"
    t.index ["user_id"], name: "index_clients_on_user_id"
  end

  create_table "comments", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "transaction_task_id", null: false
    t.uuid "user_id", null: false
    t.text "content", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["transaction_task_id"], name: "index_comments_on_transaction_task_id"
    t.index ["user_id"], name: "index_comments_on_user_id"
  end

  create_table "connected_account_calendar_events", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "transaction_task_id", null: false
    t.uuid "connected_account_id", null: false
    t.string "external_event_id", null: false
    t.string "external_calendar_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["connected_account_id"], name: "idx_on_connected_account_id_6b4d3856eb"
    t.index ["transaction_task_id", "connected_account_id"], name: "index_connected_account_calendar_events_on_task_and_account", unique: true
    t.index ["transaction_task_id"], name: "index_connected_account_calendar_events_on_transaction_task_id"
  end

  create_table "connected_accounts", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.string "provider", null: false
    t.string "uid", null: false
    t.json "auth_data"
    t.string "picture"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "selected_calendar_id"
    t.string "selected_calendar_name"
    t.index ["provider", "uid"], name: "index_connected_accounts_on_provider_and_uid", unique: true
    t.index ["user_id"], name: "index_connected_accounts_on_user_id"
  end

  create_table "contacts", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "vendor_type"
    t.string "company_name"
    t.string "individual_name"
    t.string "phone_number"
    t.string "email"
    t.string "website"
    t.string "license"
    t.text "notes"
    t.boolean "is_favorite", default: false
    t.string "external_id"
    t.string "external_provider"
    t.uuid "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.decimal "ai_confidence", precision: 3, scale: 2
    t.text "ai_reasoning"
    t.index ["external_id", "external_provider"], name: "index_contacts_on_external_id_and_external_provider", unique: true, where: "((external_id IS NOT NULL) AND (external_provider IS NOT NULL))"
    t.index ["is_favorite"], name: "index_contacts_on_is_favorite"
    t.index ["user_id", "email"], name: "index_contacts_on_user_id_and_email", unique: true, where: "(email IS NOT NULL)"
    t.index ["user_id"], name: "index_contacts_on_user_id"
    t.index ["vendor_type"], name: "index_contacts_on_vendor_type"
  end

  create_table "jwt_denylists", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "jti"
    t.datetime "exp"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["jti"], name: "index_jwt_denylists_on_jti"
  end

  create_table "message_drafts", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.uuid "contact_id"
    t.uuid "transaction_id"
    t.string "recipient_name", null: false
    t.string "recipient_email"
    t.string "recipient_phone"
    t.string "message_type", null: false
    t.text "subject"
    t.text "body", null: false
    t.string "status", default: "pending", null: false
    t.datetime "expires_at"
    t.string "recipient_type"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["contact_id"], name: "index_message_drafts_on_contact_id"
    t.index ["expires_at"], name: "index_message_drafts_on_expires_at"
    t.index ["status"], name: "index_message_drafts_on_status"
    t.index ["transaction_id"], name: "index_message_drafts_on_transaction_id"
    t.index ["user_id"], name: "index_message_drafts_on_user_id"
  end

  create_table "noticed_events", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "type"
    t.string "record_type"
    t.uuid "record_id"
    t.jsonb "params"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "notifications_count"
    t.index ["record_type", "record_id"], name: "index_noticed_events_on_record"
  end

  create_table "noticed_notifications", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "type"
    t.uuid "event_id", null: false
    t.string "recipient_type", null: false
    t.uuid "recipient_id", null: false
    t.datetime "read_at", precision: nil
    t.datetime "seen_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["event_id"], name: "index_noticed_notifications_on_event_id"
    t.index ["recipient_type", "recipient_id"], name: "index_noticed_notifications_on_recipient"
  end

  create_table "notification_triggers", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "team_id", null: false
    t.uuid "team_notification_type_id", null: false
    t.string "trigger_type", null: false
    t.jsonb "trigger_condition", default: {}, null: false
    t.boolean "is_active", default: true, null: false
    t.integer "priority", default: 1, null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["is_active"], name: "index_notification_triggers_on_is_active"
    t.index ["team_id", "trigger_type"], name: "index_notification_triggers_on_team_id_and_trigger_type"
    t.index ["team_id"], name: "index_notification_triggers_on_team_id"
    t.index ["team_notification_type_id"], name: "index_notification_triggers_on_team_notification_type_id"
  end

  create_table "purchase_and_sale_agreement_types", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "name", null: false
    t.index ["name"], name: "index_purchase_and_sale_agreement_types_on_name", unique: true
  end

  create_table "rollout_credentials", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.string "credential_id", null: false
    t.string "app_key", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "metadata", default: {}, null: false
    t.index ["app_key"], name: "index_rollout_credentials_on_app_key"
    t.index ["user_id", "credential_id"], name: "index_rollout_credentials_on_user_id_and_credential_id", unique: true
    t.index ["user_id"], name: "index_rollout_credentials_on_user_id"
  end

  create_table "sms_responses", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.string "message_sid"
    t.string "from_phone"
    t.string "to_phone"
    t.text "message_body"
    t.json "media_urls"
    t.datetime "received_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_sms_responses_on_user_id"
  end

  create_table "subscription_plans", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "name", null: false
    t.index ["name"], name: "index_subscription_plans_on_name", unique: true
  end

  create_table "tasks", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "name", null: false
    t.text "description"
    t.text "information"
    t.string "link"
    t.integer "due_date"
    t.string "due_date_string"
    t.integer "transaction_task_type", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "listing_type"
  end

  create_table "tasks_transactions", id: false, force: :cascade do |t|
    t.uuid "task_id", null: false
    t.uuid "transaction_id", null: false
    t.index ["task_id", "transaction_id"], name: "index_tasks_transactions_on_task_id_and_transaction_id", unique: true
    t.index ["task_id"], name: "index_tasks_transactions_on_task_id"
    t.index ["transaction_id"], name: "index_tasks_transactions_on_transaction_id"
  end

  create_table "team_invitations", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "email", null: false
    t.integer "role", default: 0, null: false
    t.uuid "team_id", null: false
    t.integer "status", default: 0, null: false
    t.uuid "user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "invited_by_id"
    t.index ["email"], name: "index_team_invitations_on_email"
    t.index ["invited_by_id"], name: "index_team_invitations_on_invited_by_id"
    t.index ["team_id"], name: "index_team_invitations_on_team_id"
  end

  create_table "team_notification_templates", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "team_notification_type_id", null: false
    t.string "channel", null: false
    t.string "subject_template"
    t.text "content_template", null: false
    t.text "html_template"
    t.boolean "is_active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["channel"], name: "index_team_notification_templates_on_channel"
    t.index ["team_notification_type_id", "channel"], name: "index_team_templates_on_type_and_channel", unique: true
  end

  create_table "team_notification_types", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "team_id", null: false
    t.string "name", null: false
    t.text "description"
    t.string "category", null: false
    t.boolean "default_enabled", default: true, null: false
    t.boolean "is_system_default", default: false, null: false
    t.uuid "created_by_user_id"
    t.json "trigger_config"
    t.json "available_channels", default: ["email", "in_app"], null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["category"], name: "index_team_notification_types_on_category"
    t.index ["is_system_default"], name: "index_team_notification_types_on_is_system_default"
    t.index ["team_id", "name"], name: "index_team_notification_types_on_team_id_and_name", unique: true
  end

  create_table "team_users", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.uuid "team_id", null: false
    t.integer "role", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["team_id"], name: "index_team_users_on_team_id"
    t.index ["user_id"], name: "index_team_users_on_user_id"
  end

  create_table "teams", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "name"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "description"
    t.string "contact_email"
    t.datetime "suspended_at", precision: nil
  end

  create_table "transaction_coordinators", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.string "company_name"
    t.string "name_of_individual"
    t.text "what_counties_serve"
    t.string "phone"
    t.string "email"
    t.string "website"
    t.string "license"
    t.text "socials"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_transaction_coordinators_on_email"
    t.index ["license"], name: "index_transaction_coordinators_on_license"
    t.index ["user_id"], name: "index_transaction_coordinators_on_user_id"
  end

  create_table "transaction_task_comments", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "transaction_task_id", null: false
    t.uuid "user_id", null: false
    t.text "content", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["transaction_task_id"], name: "index_transaction_task_comments_on_transaction_task_id"
    t.index ["user_id"], name: "index_transaction_task_comments_on_user_id"
  end

  create_table "transaction_task_statuses", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "name", null: false
    t.index ["name"], name: "index_transaction_task_statuses_on_name", unique: true
  end

  create_table "transaction_task_types", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "name", null: false
    t.index ["name"], name: "index_transaction_task_types_on_name", unique: true
  end

  create_table "transaction_tasks", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "due_date", null: false
    t.boolean "completed", default: false, null: false
    t.uuid "transaction_id", null: false
    t.text "description"
    t.text "information"
    t.string "name"
    t.uuid "task_id"
    t.integer "transaction_task_type", default: 0, null: false
    t.integer "status", default: 1, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "checklist_task_id"
    t.integer "priority", default: 1
    t.index ["checklist_task_id"], name: "index_transaction_tasks_on_checklist_task_id"
    t.index ["task_id"], name: "index_transaction_tasks_on_task_id"
    t.index ["transaction_id"], name: "index_transaction_tasks_on_transaction_id"
  end

  create_table "transaction_tms_syncs", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "transaction_id", null: false
    t.uuid "rollout_credential_id", null: false
    t.string "external_id"
    t.string "status", default: "pending", null: false
    t.text "last_error"
    t.integer "error_count", default: 0, null: false
    t.datetime "last_error_at"
    t.datetime "last_synced_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["rollout_credential_id"], name: "index_transaction_tms_syncs_on_rollout_credential_id"
    t.index ["status"], name: "index_transaction_tms_syncs_on_status"
    t.index ["transaction_id", "rollout_credential_id"], name: "idx_tms_syncs_txn_credential", unique: true
    t.index ["transaction_id"], name: "index_transaction_tms_syncs_on_transaction_id"
  end

  create_table "transactions", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.float "amount", null: false
    t.text "description", null: false
    t.datetime "date", null: false
    t.string "address", null: false
    t.string "agent_email"
    t.string "agent_name"
    t.boolean "agent_paid"
    t.string "agent_phone"
    t.string "broker_mint_email"
    t.string "buyer_comm"
    t.string "city_state"
    t.datetime "close_date"
    t.float "closing_costs"
    t.float "earnest_money"
    t.string "escrow_address"
    t.string "escrow_officer"
    t.string "escrow_agent_email"
    t.string "extension"
    t.string "fb"
    t.string "ig"
    t.text "items_that_stay"
    t.string "lender"
    t.float "list_sale_percent"
    t.string "listing_comm"
    t.float "listing_price"
    t.string "nwmls_number"
    t.string "parcel_number"
    t.datetime "pend_date"
    t.boolean "referral"
    t.boolean "status_changed_nwmls"
    t.string "title_co"
    t.string "title_number"
    t.string "title_officer"
    t.datetime "age"
    t.uuid "user_id", null: false
    t.json "buyers_and_sellers"
    t.text "representing", default: [], array: true
    t.boolean "is_active", default: true, null: false
    t.datetime "archived_at"
    t.datetime "deleted_at"
    t.boolean "deleted", default: false, null: false
    t.integer "psa_type"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "transaction_category"
    t.uuid "team_id"
    t.integer "listing_type"
    t.integer "status", default: 0, null: false
    t.boolean "tms_sync_enabled", default: true, null: false
    t.string "cadet_command", limit: 80
    t.index ["status"], name: "index_transactions_on_status"
    t.index ["team_id"], name: "index_transactions_on_team_id"
    t.index ["tms_sync_enabled"], name: "index_transactions_on_tms_sync_enabled"
    t.index ["user_id", "cadet_command"], name: "index_transactions_on_user_id_and_cadet_command", unique: true, where: "((cadet_command IS NOT NULL) AND ((cadet_command)::text <> ''::text))"
    t.index ["user_id"], name: "index_transactions_on_user_id"
  end

  create_table "user_chats", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.string "title", null: false
    t.jsonb "messages", default: [], null: false
    t.integer "status", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "context_transaction_id"
    t.index ["created_at"], name: "index_user_chats_on_created_at"
    t.index ["status"], name: "index_user_chats_on_status"
    t.index ["user_id"], name: "index_user_chats_on_user_id"
  end

  create_table "user_emails", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.string "email", null: false
    t.boolean "verified", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_user_emails_on_email", unique: true
    t.index ["user_id"], name: "index_user_emails_on_user_id"
  end

  create_table "user_notification_preferences_v2", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.string "notification_type", null: false
    t.string "title", null: false
    t.text "description"
    t.boolean "email_enabled", default: true, null: false
    t.boolean "sms_enabled", default: false, null: false
    t.boolean "in_app_enabled", default: true, null: false
    t.boolean "push_enabled", default: false, null: false
    t.string "frequency", default: "realTime", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "last_notification_sent_at"
    t.index ["frequency"], name: "index_user_notification_preferences_v2_on_frequency"
    t.index ["notification_type"], name: "index_user_notification_preferences_v2_on_notification_type"
    t.index ["user_id", "notification_type"], name: "index_user_notification_preferences_v2_on_user_and_type", unique: true
    t.index ["user_id"], name: "index_user_notification_preferences_v2_on_user_id"
  end

  create_table "user_phone_numbers", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "phone_number"
    t.uuid "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_user_phone_numbers_on_user_id"
  end

  create_table "user_uploads", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "related_transaction_id"
    t.json "ai_processing_result"
    t.datetime "ai_processing_cached_at"
    t.integer "ai_processing_status", default: 0
    t.text "extracted_text"
    t.integer "extraction_status", default: 0
    t.boolean "scanned", default: false
    t.datetime "extraction_cached_at"
    t.boolean "processing_cancelled", default: false, null: false
    t.string "ai_processing_error_message"
    t.index ["extraction_status"], name: "index_user_uploads_on_extraction_status"
    t.index ["processing_cancelled"], name: "index_user_uploads_on_processing_cancelled"
    t.index ["related_transaction_id"], name: "index_user_uploads_on_related_transaction_id"
    t.index ["user_id"], name: "index_user_uploads_on_user_id"
  end

  create_table "users", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "email", null: false
    t.string "encrypted_password", null: false
    t.boolean "onboarding_completed", default: false, null: false
    t.boolean "started_onboarding", default: false, null: false
    t.string "last_name"
    t.string "name", null: false
    t.string "nickname"
    t.string "picture"
    t.uuid "subscription_plan_id"
    t.string "stripe_customer_id"
    t.string "reset_password_token"
    t.datetime "reset_password_sent_at"
    t.datetime "remember_created_at"
    t.integer "sign_in_count", default: 0, null: false
    t.datetime "current_sign_in_at"
    t.datetime "last_sign_in_at"
    t.string "current_sign_in_ip"
    t.string "last_sign_in_ip"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "is_superadmin", default: false, null: false
    t.datetime "suspended_at", precision: nil
    t.string "ical_token"
    t.integer "user_type", default: 0, null: false
    t.string "license_number"
    t.string "brokerage_name"
    t.string "managing_broker"
    t.string "website"
    t.string "stripe_subscription_id"
    t.string "stripe_subscription_status"
    t.datetime "subscription_current_period_end"
    t.boolean "subscription_cancel_at_period_end", default: false
    t.datetime "trial_used_at"
    t.datetime "trial_ends_at"
    t.datetime "trial_reminder_sent_at"
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["ical_token"], name: "index_users_on_ical_token", unique: true
    t.index ["is_superadmin"], name: "index_users_on_is_superadmin"
    t.index ["reset_password_token"], name: "index_users_on_reset_password_token", unique: true
    t.index ["stripe_customer_id"], name: "index_users_on_stripe_customer_id", unique: true
    t.index ["stripe_subscription_id"], name: "index_users_on_stripe_subscription_id", unique: true
    t.index ["stripe_subscription_status"], name: "index_users_on_stripe_subscription_status"
    t.index ["subscription_plan_id"], name: "index_users_on_subscription_plan_id"
    t.index ["trial_ends_at"], name: "index_users_on_trial_ends_at"
    t.index ["user_type"], name: "index_users_on_user_type"
  end

  create_table "waitlist_customers", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "name", null: false
    t.string "email", null: false
    t.string "phone_number", null: false
    t.string "address", null: false
    t.string "postal_code", null: false
    t.string "stripe_customer_id"
    t.string "stripe_setup_intent_id"
    t.string "stripe_payment_method_id"
    t.string "selected_plan", default: "PREMIUM_MONTHLY", null: false
    t.boolean "converted_to_user", default: false
    t.datetime "converted_at"
    t.uuid "user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "city", default: "", null: false
    t.string "state", default: "", null: false
    t.string "promo_code"
    t.string "stripe_promotion_code_id"
    t.index ["email"], name: "index_waitlist_customers_on_email", unique: true
    t.index ["stripe_customer_id"], name: "index_waitlist_customers_on_stripe_customer_id", unique: true
    t.index ["user_id"], name: "index_waitlist_customers_on_user_id"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "agents", "users"
  add_foreign_key "cadet_templates", "users"
  add_foreign_key "checklist_tasks", "checklists"
  add_foreign_key "checklists", "teams"
  add_foreign_key "checklists", "users"
  add_foreign_key "clients", "teams"
  add_foreign_key "clients", "users"
  add_foreign_key "comments", "transaction_tasks"
  add_foreign_key "comments", "users"
  add_foreign_key "connected_account_calendar_events", "connected_accounts"
  add_foreign_key "connected_account_calendar_events", "transaction_tasks"
  add_foreign_key "connected_accounts", "users"
  add_foreign_key "contacts", "users"
  add_foreign_key "message_drafts", "users"
  add_foreign_key "notification_triggers", "team_notification_types"
  add_foreign_key "notification_triggers", "teams"
  add_foreign_key "rollout_credentials", "users"
  add_foreign_key "sms_responses", "users"
  add_foreign_key "tasks_transactions", "tasks"
  add_foreign_key "tasks_transactions", "transactions"
  add_foreign_key "team_invitations", "teams"
  add_foreign_key "team_invitations", "users"
  add_foreign_key "team_invitations", "users", column: "invited_by_id"
  add_foreign_key "team_notification_templates", "team_notification_types"
  add_foreign_key "team_notification_types", "teams"
  add_foreign_key "team_notification_types", "users", column: "created_by_user_id"
  add_foreign_key "team_users", "teams"
  add_foreign_key "team_users", "users"
  add_foreign_key "transaction_coordinators", "users"
  add_foreign_key "transaction_task_comments", "transaction_tasks"
  add_foreign_key "transaction_task_comments", "users"
  add_foreign_key "transaction_tasks", "checklist_tasks"
  add_foreign_key "transaction_tasks", "tasks"
  add_foreign_key "transaction_tasks", "transactions"
  add_foreign_key "transaction_tms_syncs", "rollout_credentials"
  add_foreign_key "transaction_tms_syncs", "transactions"
  add_foreign_key "transactions", "teams"
  add_foreign_key "transactions", "users"
  add_foreign_key "user_chats", "users"
  add_foreign_key "user_emails", "users"
  add_foreign_key "user_notification_preferences_v2", "users"
  add_foreign_key "user_phone_numbers", "users"
  add_foreign_key "user_uploads", "transactions", column: "related_transaction_id"
  add_foreign_key "user_uploads", "users"
  add_foreign_key "users", "subscription_plans"
  add_foreign_key "waitlist_customers", "users"
end
