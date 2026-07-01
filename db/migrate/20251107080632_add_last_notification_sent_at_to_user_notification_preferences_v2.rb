class AddLastNotificationSentAtToUserNotificationPreferencesV2 < ActiveRecord::Migration[8.0]
  def change
    add_column :user_notification_preferences_v2, :last_notification_sent_at, :datetime
  end
end
