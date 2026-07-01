class DropTransactionHistories < ActiveRecord::Migration[8.0]
  def change
    remove_foreign_key :transaction_histories, :transactions if foreign_key_exists?(:transaction_histories, :transactions)
    remove_foreign_key :transaction_histories, :user_uploads if foreign_key_exists?(:transaction_histories, :user_uploads)
    remove_foreign_key :transaction_histories, :users if foreign_key_exists?(:transaction_histories, :users)
    drop_table :transaction_histories if table_exists?(:transaction_histories)
  end
end
