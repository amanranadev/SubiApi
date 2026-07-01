# frozen_string_literal: true

class AddTmsSyncEnabledToTransactions < ActiveRecord::Migration[8.0]
  def change
    unless column_exists?(:transactions, :tms_sync_enabled)
      add_column :transactions, :tms_sync_enabled, :boolean, default: true, null: false
    end

    unless index_exists?(:transactions, :tms_sync_enabled)
      add_index :transactions, :tms_sync_enabled
    end
  end
end
