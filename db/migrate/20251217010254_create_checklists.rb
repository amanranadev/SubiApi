class CreateChecklists < ActiveRecord::Migration[8.0]
  def change
    create_table :checklists, id: :uuid do |t|
      t.string :name, null: false
      t.text :description
      t.boolean :is_global, default: false, null: false
      t.references :user, type: :uuid, foreign_key: true
      t.references :team, type: :uuid, foreign_key: true
      t.timestamps
    end

    add_index :checklists, :is_global
  end
end
