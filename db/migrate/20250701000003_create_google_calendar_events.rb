class CreateGoogleCalendarEvents < ActiveRecord::Migration[8.0]
  def change
    create_table :google_calendar_events, id: :uuid do |t|
      t.references :transaction_task, null: false, foreign_key: true, type: :uuid
      t.references :connected_account, null: false, foreign_key: true, type: :uuid
      t.string :google_event_id, null: false
      t.string :google_calendar_id, null: false

      t.timestamps
    end

    add_index :google_calendar_events, [ :transaction_task_id, :connected_account_id ], unique: true, name: 'index_google_calendar_events_on_task_and_account'
  end
end
