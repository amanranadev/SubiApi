class AddRelatedTransactionToUserUpload < ActiveRecord::Migration[8.0]
  def change
    add_reference :user_uploads, :related_transaction, null: true, type: :uuid
    add_foreign_key :user_uploads, :transactions, column: :related_transaction_id
  end
end
