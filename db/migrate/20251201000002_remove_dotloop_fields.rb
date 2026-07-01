# frozen_string_literal: true

# Removes unused Dotloop integration fields.
# The Dotloop sync feature was never operational - users connecting TMS integrations
# now use Rollout (see rollout_credentials table) but sync functionality is not yet implemented.
class RemoveDotloopFields < ActiveRecord::Migration[8.0]
  def change
    # Remove user fields
    remove_index :users, :dotloop_sync_enabled, if_exists: true
    remove_column :users, :dotloop_sync_enabled, :boolean, default: false, null: false
    remove_column :users, :dotloop_profile_id, :string

    # Remove transaction fields
    remove_index :transactions, :dotloop_loop_id, if_exists: true
    remove_column :transactions, :dotloop_loop_id, :string
    remove_column :transactions, :dotloop_synced_at, :datetime
    remove_column :transactions, :dotloop_status, :string
  end
end
