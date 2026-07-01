class ConvertTransactionCategoryToEnum < ActiveRecord::Migration[8.0]
  def up
    # Add transaction_category integer column to transactions table
    add_column :transactions, :transaction_category, :integer

    # Migrate existing data
    execute <<-SQL
      UPDATE transactions
      SET transaction_category = CASE
        WHEN transaction_categories.name = 'PSA' THEN 0
        WHEN transaction_categories.name = 'LISTING' THEN 1
        ELSE 0
      END
      FROM transaction_categories
      WHERE transactions.transaction_category_id = transaction_categories.id
    SQL

    # Remove transaction_category_id column from transactions table
    remove_column :transactions, :transaction_category_id

    # Remove transaction_categories table
    drop_table :transaction_categories
  end

  def down
    # Recreate transaction_categories table
    create_table :transaction_categories, id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
      t.string :name, null: false
      t.index [ :name ], name: "index_transaction_categories_on_name", unique: true
    end

    # Add transaction_category_id column back to transactions table
    add_column :transactions, :transaction_category_id, :uuid

    # Create the default categories
    execute <<-SQL
      INSERT INTO transaction_categories (id, name) VALUES#{' '}
      (gen_random_uuid(), 'PSA'),
      (gen_random_uuid(), 'LISTING')
    SQL

    # Migrate data back
    execute <<-SQL
      UPDATE transactions
      SET transaction_category_id = (
        SELECT id FROM transaction_categories#{' '}
        WHERE name = CASE
          WHEN transactions.transaction_category = 0 THEN 'PSA'
          WHEN transactions.transaction_category = 1 THEN 'LISTING'
          ELSE 'PSA'
        END
        LIMIT 1
      )
    SQL

    # Make transaction_category_id not null
    change_column_null :transactions, :transaction_category_id, false

    # Add index for transaction_category_id
    add_index :transactions, :transaction_category_id

    # Remove transaction_category column
    remove_column :transactions, :transaction_category
  end
end
