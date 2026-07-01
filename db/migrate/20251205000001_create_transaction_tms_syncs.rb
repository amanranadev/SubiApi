# frozen_string_literal: true

# Creates a table to track TMS sync status for each transaction-credential pair.
# This enables:
# - Syncing one transaction to multiple TMS systems
# - Tracking sync status, errors, and history per TMS
# - Future UI to show sync health to users
class CreateTransactionTmsSyncs < ActiveRecord::Migration[8.0]
  def change
    create_table :transaction_tms_syncs, id: :uuid do |t|
      t.references :transaction, null: false, foreign_key: true, type: :uuid
      t.references :rollout_credential, null: false, foreign_key: true, type: :uuid

      # External TMS reference (e.g., Dotloop loop ID, SkySlope transaction ID)
      t.string :external_id

      # Sync status: pending, synced, failed, deleted
      t.string :status, null: false, default: "pending"

      # Error tracking
      t.text :last_error
      t.integer :error_count, null: false, default: 0
      t.datetime :last_error_at

      # Timing
      t.datetime :last_synced_at

      t.timestamps

      # Ensure one sync record per transaction + credential
      t.index %i[transaction_id rollout_credential_id],
              unique: true,
              name: "idx_tms_syncs_txn_credential"

      # For querying failed/pending syncs
      t.index :status
    end
  end
end
