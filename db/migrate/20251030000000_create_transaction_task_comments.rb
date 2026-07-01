class CreateTransactionTaskComments < ActiveRecord::Migration[7.0]
  def change
    create_table :transaction_task_comments, id: :uuid do |t|
      t.uuid :transaction_task_id, null: false
      t.uuid :user_id, null: false
      t.text :content, null: false

      t.timestamps
    end

    add_index :transaction_task_comments, :transaction_task_id
    add_index :transaction_task_comments, :user_id
    add_foreign_key :transaction_task_comments, :transaction_tasks
    add_foreign_key :transaction_task_comments, :users
  end
end
