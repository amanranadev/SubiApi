class AddTransactionTaskTypeEnum < ActiveRecord::Migration[8.0]
  def up
    # Add enum columns to transaction_tasks and tasks tables
    add_column :transaction_tasks, :transaction_task_type_enum, :integer
    add_column :tasks, :transaction_task_type_enum, :integer

    # Migrate data from the old relationship to the new enum field
    # TASK = 0, FORM = 1
    execute <<-SQL
      UPDATE transaction_tasks
      SET transaction_task_type_enum = CASE
        WHEN transaction_task_types.name = 'TASK' THEN 0
        WHEN transaction_task_types.name = 'FORM' THEN 1
        ELSE 0
      END
      FROM transaction_task_types
      WHERE transaction_tasks.transaction_task_type_id = transaction_task_types.id;

      UPDATE tasks
      SET transaction_task_type_enum = CASE
        WHEN transaction_task_types.name = 'TASK' THEN 0
        WHEN transaction_task_types.name = 'FORM' THEN 1
        ELSE 0
      END
      FROM transaction_task_types
      WHERE tasks.transaction_task_type_id = transaction_task_types.id;
    SQL

    # Make the new columns non-nullable with default values
    change_column_null :transaction_tasks, :transaction_task_type_enum, false
    change_column_default :transaction_tasks, :transaction_task_type_enum, 0

    change_column_null :tasks, :transaction_task_type_enum, false
    change_column_default :tasks, :transaction_task_type_enum, 0

    # Remove the foreign key constraints
    remove_foreign_key :transaction_tasks, :transaction_task_types
    remove_foreign_key :tasks, :transaction_task_types

    # Remove the old columns
    remove_column :transaction_tasks, :transaction_task_type_id
    remove_column :tasks, :transaction_task_type_id

    # Rename the new columns to the original names
    rename_column :transaction_tasks, :transaction_task_type_enum, :transaction_task_type
    rename_column :tasks, :transaction_task_type_enum, :transaction_task_type
  end

  def down
    # Add back the old columns
    add_column :transaction_tasks, :transaction_task_type_id, :bigint
    add_column :tasks, :transaction_task_type_id, :bigint

    # Rename the enum columns back to their temporary names
    rename_column :transaction_tasks, :transaction_task_type, :transaction_task_type_enum
    rename_column :tasks, :transaction_task_type, :transaction_task_type_enum

    # Ensure the transaction_task_types table exists and has the necessary records
    # This assumes the table wasn't dropped in a subsequent migration
    unless ActiveRecord::Base.connection.table_exists?(:transaction_task_types)
      create_table :transaction_task_types do |t|
        t.string :name, null: false
        t.index [ :name ], name: 'index_transaction_task_types_on_name', unique: true
      end

      # Insert the basic types
      execute <<-SQL
        INSERT INTO transaction_task_types (name) VALUES ('TASK'), ('FORM');
      SQL
    end

    # Migrate data back from the enum to the relationship
    execute <<-SQL
      UPDATE transaction_tasks
      SET transaction_task_type_id = (
        SELECT id FROM transaction_task_types
        WHERE name = CASE
          WHEN transaction_tasks.transaction_task_type_enum = 0 THEN 'TASK'
          WHEN transaction_tasks.transaction_task_type_enum = 1 THEN 'FORM'
          ELSE 'TASK'
        END
        LIMIT 1
      );

      UPDATE tasks
      SET transaction_task_type_id = (
        SELECT id FROM transaction_task_types
        WHERE name = CASE
          WHEN tasks.transaction_task_type_enum = 0 THEN 'TASK'
          WHEN tasks.transaction_task_type_enum = 1 THEN 'FORM'
          ELSE 'TASK'
        END
        LIMIT 1
      );
    SQL

    # Make the old columns non-nullable
    change_column_null :transaction_tasks, :transaction_task_type_id, false
    change_column_null :tasks, :transaction_task_type_id, false

    # Add back the foreign key constraints
    add_foreign_key :transaction_tasks, :transaction_task_types
    add_foreign_key :tasks, :transaction_task_types

    # Remove the enum columns
    remove_column :transaction_tasks, :transaction_task_type_enum
    remove_column :tasks, :transaction_task_type_enum
  end
end
