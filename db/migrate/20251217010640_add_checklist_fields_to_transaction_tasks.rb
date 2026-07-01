class AddChecklistFieldsToTransactionTasks < ActiveRecord::Migration[8.0]
  def change
    add_reference :transaction_tasks, :checklist_task, type: :uuid, foreign_key: true
    add_column :transaction_tasks, :priority, :integer, default: 1
  end
end
