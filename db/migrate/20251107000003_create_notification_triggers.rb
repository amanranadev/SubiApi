class CreateNotificationTriggers < ActiveRecord::Migration[8.0]
  def change
    return if table_exists?(:notification_triggers)

    create_table :notification_triggers, id: :uuid, default: -> { "gen_random_uuid()" } do |t|
      t.uuid :team_id, null: false
      t.uuid :team_notification_type_id, null: false
      t.string :trigger_type, null: false
      t.jsonb :trigger_condition, default: {}, null: false
      t.boolean :is_active, default: true, null: false
      t.integer :priority, default: 1, null: false
      t.text :description
      t.timestamps null: false
    end

    add_index :notification_triggers, :is_active
    add_index :notification_triggers, :team_id
    add_index :notification_triggers, [ :team_id, :trigger_type ]
    add_index :notification_triggers, :team_notification_type_id
    add_foreign_key :notification_triggers, :teams
    add_foreign_key :notification_triggers, :team_notification_types
  end
end
