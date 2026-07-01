class CreateTeamNotificationTemplates < ActiveRecord::Migration[8.0]
  def change
    return if table_exists?(:team_notification_templates)

    create_table :team_notification_templates, id: :uuid, default: -> { "gen_random_uuid()" } do |t|
      t.uuid :team_notification_type_id, null: false
      t.string :channel, null: false
      t.string :subject_template
      t.text :content_template, null: false
      t.text :html_template
      t.boolean :is_active, default: true, null: false
      t.timestamps null: false
    end

    add_index :team_notification_templates, :channel
    add_index :team_notification_templates, [ :team_notification_type_id, :channel ], unique: true, name: "index_team_templates_on_type_and_channel"
    add_foreign_key :team_notification_templates, :team_notification_types
  end
end
