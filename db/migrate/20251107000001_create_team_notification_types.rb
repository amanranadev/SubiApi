class CreateTeamNotificationTypes < ActiveRecord::Migration[8.0]
  def change
    return if table_exists?(:team_notification_types)

    create_table :team_notification_types, id: :uuid, default: -> { "gen_random_uuid()" } do |t|
      t.uuid :team_id, null: false
      t.string :name, null: false
      t.text :description
      t.string :category, null: false
      t.boolean :default_enabled, default: true, null: false
      t.boolean :is_system_default, default: false, null: false
      t.uuid :created_by_user_id
      t.json :trigger_config
      t.json :available_channels, default: [ "email", "in_app" ], null: false
      t.timestamps null: false
    end

    add_index :team_notification_types, :category
    add_index :team_notification_types, :is_system_default
    add_index :team_notification_types, [ :team_id, :name ], unique: true
    add_foreign_key :team_notification_types, :teams
    add_foreign_key :team_notification_types, :users, column: :created_by_user_id
  end
end
