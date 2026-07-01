class DropTransactionTaskTypesTable < ActiveRecord::Migration[8.0]
  def up
    drop_table :transaction_task_types
  end

  def down
    create_table :transaction_task_types do |t|
      t.string :name, null: false
      t.index [ :name ], name: 'index_transaction_task_types_on_name', unique: true
    end

    # Insert the basic types
    execute <<-SQL
      INSERT INTO transaction_task_types (name) VALUES ('TASK'), ('FORM');
    SQL
  end
end
