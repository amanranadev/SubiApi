class AddGoogleCalendarFieldsToTransactionTasks < ActiveRecord::Migration[8.0]
  def change
    add_column :transaction_tasks, :google_calendar_event_id, :string
    add_column :transaction_tasks, :google_calendar_id, :string
    add_index :transaction_tasks, :google_calendar_event_id
  end
end
