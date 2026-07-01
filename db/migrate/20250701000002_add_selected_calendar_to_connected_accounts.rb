class AddSelectedCalendarToConnectedAccounts < ActiveRecord::Migration[8.0]
  def change
    add_column :connected_accounts, :selected_calendar_id, :string
    add_column :connected_accounts, :selected_calendar_name, :string
  end
end
