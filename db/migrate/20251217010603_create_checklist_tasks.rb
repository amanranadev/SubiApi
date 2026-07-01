class CreateChecklistTasks < ActiveRecord::Migration[8.0]
  def change
    create_table :checklist_tasks, id: :uuid do |t|
      t.references :checklist, type: :uuid, null: false, foreign_key: true
      t.string :name, null: false
      t.integer :days_offset, default: 0, null: false
      t.integer :priority, default: 1, null: false
      t.integer :position, default: 0, null: false
      t.timestamps
    end

    add_index :checklist_tasks, [ :checklist_id, :position ]
  end
end
