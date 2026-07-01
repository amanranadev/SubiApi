class ConvertListingTypeToEnum < ActiveRecord::Migration[7.0]
  def up
    # Add listing_type integer column to tasks table
    add_column :tasks, :listing_type, :integer

    # Migrate data from tasks_listing_types join table to tasks table
    execute <<-SQL
      UPDATE tasks
      SET listing_type = (
        SELECT CASE listing_types.name
          WHEN 'RESIDENTIAL' THEN 0
          WHEN 'VACANT_LAND' THEN 1
          WHEN 'MANUFACTURED_HOME_LEASED_LAND' THEN 2
          WHEN 'CONDOMINIUM' THEN 3
        END
        FROM tasks_listing_types
        JOIN listing_types ON tasks_listing_types.listing_type_id = listing_types.id
        WHERE tasks_listing_types.task_id = tasks.id
        LIMIT 1
      )
    SQL

    # Add listing_type integer column to transactions table
    add_column :transactions, :listing_type_enum, :integer

    # Migrate data from listing_type_id to listing_type_enum in transactions table
    execute <<-SQL
      UPDATE transactions
      SET listing_type_enum = (
        SELECT CASE listing_types.name
          WHEN 'RESIDENTIAL' THEN 0
          WHEN 'VACANT_LAND' THEN 1
          WHEN 'MANUFACTURED_HOME_LEASED_LAND' THEN 2
          WHEN 'CONDOMINIUM' THEN 3
        END
        FROM listing_types
        WHERE listing_types.id = transactions.listing_type_id
      )
    SQL

    # Remove foreign key constraints
    remove_foreign_key :tasks_listing_types, :listing_types
    remove_foreign_key :tasks_listing_types, :tasks
    remove_foreign_key :transactions, :listing_types

    # Remove indexes
    remove_index :tasks_listing_types, [ :task_id, :listing_type_id ], if_exists: true
    remove_index :tasks_listing_types, :task_id, if_exists: true
    remove_index :tasks_listing_types, :listing_type_id, if_exists: true
    remove_index :transactions, :listing_type_id, if_exists: true
    remove_index :listing_types, :name, if_exists: true

    # Remove columns and tables
    remove_column :transactions, :listing_type_id
    drop_table :tasks_listing_types
    drop_table :listing_types

    # Rename the new column in transactions table
    rename_column :transactions, :listing_type_enum, :listing_type
  end

  def down
    # Create listing_types table
    create_table :listing_types do |t|
      t.string :name, null: false, index: { unique: true }
    end

    # Seed listing_types table
    execute <<-SQL
      INSERT INTO listing_types (id, name) VALUES
      (1, 'RESIDENTIAL'),
      (2, 'VACANT_LAND'),
      (3, 'MANUFACTURED_HOME_LEASED_LAND'),
      (4, 'CONDOMINIUM');
    SQL

    # Create tasks_listing_types join table
    create_table :tasks_listing_types, id: false do |t|
      t.references :task, null: false, foreign_key: true
      t.references :listing_type, null: false, foreign_key: true
      t.index [ :task_id, :listing_type_id ], unique: true
    end

    # Add listing_type_id column to transactions table
    add_column :transactions, :listing_type_id, :integer
    add_index :transactions, :listing_type_id
    add_foreign_key :transactions, :listing_types

    # Migrate data from listing_type enum to listing_type_id in transactions table
    execute <<-SQL
      UPDATE transactions
      SET listing_type_id = (
        CASE listing_type
          WHEN 0 THEN 1
          WHEN 1 THEN 2
          WHEN 2 THEN 3
          WHEN 3 THEN 4
        END
      )
      WHERE listing_type IS NOT NULL
    SQL

    # Migrate data from listing_type enum to tasks_listing_types join table
    execute <<-SQL
      INSERT INTO tasks_listing_types (task_id, listing_type_id)
      SELECT id,#{' '}
        CASE listing_type
          WHEN 0 THEN 1
          WHEN 1 THEN 2
          WHEN 2 THEN 3
          WHEN 3 THEN 4
        END
      FROM tasks
      WHERE listing_type IS NOT NULL
    SQL

    # Remove listing_type column from tasks table
    remove_column :tasks, :listing_type

    # Remove listing_type column from transactions table
    remove_column :transactions, :listing_type
  end
end
