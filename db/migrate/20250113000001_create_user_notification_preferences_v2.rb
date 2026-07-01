class CreateUserNotificationPreferencesV2 < ActiveRecord::Migration[8.0]
  def change
    create_table :user_notification_preferences_v2, id: :uuid do |t|
      t.references :user, null: false, foreign_key: true, type: :uuid
      t.string :notification_type, null: false
      t.string :title, null: false
      t.text :description
      t.boolean :email_enabled, default: true, null: false
      t.boolean :sms_enabled, default: false, null: false
      t.boolean :in_app_enabled, default: true, null: false
      t.boolean :push_enabled, default: false, null: false
      t.string :frequency, default: 'realTime', null: false
      t.timestamps
    end

    add_index :user_notification_preferences_v2, [ :user_id, :notification_type ],
              unique: true, name: 'index_user_notification_preferences_v2_on_user_and_type'
    add_index :user_notification_preferences_v2, :notification_type
    add_index :user_notification_preferences_v2, :frequency
  end
end
