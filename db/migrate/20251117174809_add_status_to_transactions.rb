class AddStatusToTransactions < ActiveRecord::Migration[8.0]
  def up
    add_column :transactions, :status, :integer, default: 0, null: false

    execute <<-SQL
      UPDATE transactions
      SET status = CASE
        WHEN archived_at IS NOT NULL THEN 3
        WHEN is_active = true THEN 0
        WHEN is_active = false THEN 0
        ELSE 0
      END
    SQL

    add_index :transactions, :status
  end

  def down
    remove_index :transactions, :status
    remove_column :transactions, :status
  end
end
