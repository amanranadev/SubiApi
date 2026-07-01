class RemoveLegacyCalendarColumnsFromTransactionTasks < ActiveRecord::Migration[8.0]
  def change
    remove_column :transaction_tasks, :google_calendar_event_id, :string
    remove_column :transaction_tasks, :google_calendar_id, :string
  end
end
