class ConvertTransactionTaskStatusToEnum < ActiveRecord::Migration[8.0]
  def up
    # Add status column to transaction_tasks
    add_column :transaction_tasks, :status, :integer

    # Migrate data from transaction_task_status to the new status column
    execute <<-SQL
      UPDATE transaction_tasks
      SET status = CASE#{' '}
        WHEN transaction_task_statuses.name = 'PAST_DUE' THEN 0
        WHEN transaction_task_statuses.name = 'ON_TRACK' THEN 1
        WHEN transaction_task_statuses.name = 'COMING_UP' THEN 2
        ELSE 1 -- Default to ON_TRACK if unknown
      END
      FROM transaction_task_statuses
      WHERE transaction_tasks.transaction_task_status_id = transaction_task_statuses.id
    SQL

    # Make status not nullable with a default value
    change_column_null :transaction_tasks, :status, false
    change_column_default :transaction_tasks, :status, 1 # Default to ON_TRACK

    # Remove the foreign key constraint
    remove_foreign_key :transaction_tasks, :transaction_task_statuses

    # Remove the transaction_task_status_id column
    remove_column :transaction_tasks, :transaction_task_status_id

    # Drop the transaction_task_statuses table
    drop_table :transaction_task_statuses
  end

  def down
    # Recreate the transaction_task_statuses table
    create_table :transaction_task_statuses do |t|
      t.string :name, null: false
      t.index [ :name ], name: "index_transaction_task_statuses_on_name", unique: true
    end

    # Insert the standard statuses
    execute <<-SQL
      INSERT INTO transaction_task_statuses (name) VALUES#{' '}
      ('PAST_DUE'), ('ON_TRACK'), ('COMING_UP')
    SQL

    # Add the transaction_task_status_id column back
    add_reference :transaction_tasks, :transaction_task_status, foreign_key: true

    # Migrate data back from status to transaction_task_status_id
    execute <<-SQL
      UPDATE transaction_tasks
      SET transaction_task_status_id = CASE#{' '}
        WHEN status = 0 THEN (SELECT id FROM transaction_task_statuses WHERE name = 'PAST_DUE')
        WHEN status = 1 THEN (SELECT id FROM transaction_task_statuses WHERE name = 'ON_TRACK')
        WHEN status = 2 THEN (SELECT id FROM transaction_task_statuses WHERE name = 'COMING_UP')
        ELSE (SELECT id FROM transaction_task_statuses WHERE name = 'ON_TRACK')
      END
    SQL

    # Set default and not null constraints
    change_column_null :transaction_tasks, :transaction_task_status_id, false
    change_column_default :transaction_tasks, :transaction_task_status_id, -> { "(SELECT id FROM transaction_task_statuses WHERE name = 'COMING_UP')" }

    # Remove the status column
    remove_column :transaction_tasks, :status
  end
end
