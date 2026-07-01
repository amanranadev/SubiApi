class CreateCadetTemplates < ActiveRecord::Migration[8.0]
  def change
    create_table :cadet_templates, id: :uuid do |t|
      t.references :user, null: false, type: :uuid, foreign_key: true
      t.string :name, null: false
      t.string :source_url, null: false, default: ""
      t.string :source_tape_id
      t.string :subi_transaction_id
      t.jsonb :actions, null: false, default: []
      t.jsonb :schema_fields, null: false, default: []
      t.jsonb :latest_values, null: false, default: {}
      t.timestamps
    end

    add_index :cadet_templates, [ :user_id, :updated_at ]
  end
end
