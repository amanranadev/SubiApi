class AddDotloopFields < ActiveRecord::Migration[8.0]
  def change
    change_table :users do |t|
      t.boolean :dotloop_sync_enabled, null: false, default: false
      t.string :dotloop_profile_id
    end

    change_table :transactions do |t|
      t.string :dotloop_loop_id
      t.datetime :dotloop_synced_at
      t.string :dotloop_status
    end

    add_index :users, :dotloop_sync_enabled
    add_index :users, :dotloop_profile_id
    add_index :transactions, :dotloop_loop_id
  end
end
