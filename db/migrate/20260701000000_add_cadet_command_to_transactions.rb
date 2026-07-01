class AddCadetCommandToTransactions < ActiveRecord::Migration[8.0]
  def change
    add_column :transactions, :cadet_command, :string, limit: 80
    add_index :transactions, [ :user_id, :cadet_command ],
              unique: true,
              where: "cadet_command IS NOT NULL AND cadet_command <> ''",
              name: "index_transactions_on_user_id_and_cadet_command"
  end
end
