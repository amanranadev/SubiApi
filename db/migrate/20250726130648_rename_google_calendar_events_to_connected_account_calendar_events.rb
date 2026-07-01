class RenameGoogleCalendarEventsToConnectedAccountCalendarEvents < ActiveRecord::Migration[8.0]
  def change
    # Rename the table
    rename_table :google_calendar_events, :connected_account_calendar_events

    # Rename the columns
    rename_column :connected_account_calendar_events, :google_event_id, :external_event_id
    rename_column :connected_account_calendar_events, :google_calendar_id, :external_calendar_id

    # Rename the index
    rename_index :connected_account_calendar_events,
                 'index_google_calendar_events_on_task_and_account',
                 'index_connected_account_calendar_events_on_task_and_account'
  end
end
