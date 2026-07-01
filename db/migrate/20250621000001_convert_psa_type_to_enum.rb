class ConvertPsaTypeToEnum < ActiveRecord::Migration[8.0]
  def up
    # Add enum column to transactions
    add_column :transactions, :psa_type, :string

    # Migrate data from the association to the enum
    execute <<-SQL
      UPDATE transactions
      SET psa_type = purchase_and_sale_agreement_types.name
      FROM purchase_and_sale_agreement_types
      WHERE transactions.purchase_and_sale_agreement_type_id = purchase_and_sale_agreement_types.id
    SQL

    # Remove foreign key and column
    remove_foreign_key :transactions, :purchase_and_sale_agreement_types
    remove_column :transactions, :purchase_and_sale_agreement_type_id

    # Drop the join table
    drop_table :tasks_purchase_and_sale_agreement_types

    # Drop the table
    drop_table :purchase_and_sale_agreement_types
  end

  def down
    # Recreate the purchase_and_sale_agreement_types table
    create_table :purchase_and_sale_agreement_types do |t|
      t.string :name, null: false
      t.index [ :name ], name: 'index_purchase_and_sale_agreement_types_on_name', unique: true
    end

    # Insert the enum values
    execute <<-SQL
      INSERT INTO purchase_and_sale_agreement_types (name) VALUES
      ('RESIDENTIAL'),
      ('VACANT_LAND'),
      ('MANUFACTURED_HOME_LEASED_LAND'),
      ('CONDOMINIUM')
    SQL

    # Recreate the join table
    create_table :tasks_purchase_and_sale_agreement_types, id: false do |t|
      t.references :task, null: false, foreign_key: true
      t.references :purchase_and_sale_agreement_type, null: false, foreign_key: true,
                  index: { name: 'index_tasks_psa_types_on_psa_type_id' }
      t.index [ :task_id, :purchase_and_sale_agreement_type_id ],
              name: 'index_tasks_psa_types_unique', unique: true
    end

    # Add the foreign key column back to transactions
    add_reference :transactions, :purchase_and_sale_agreement_type, foreign_key: true

    # Migrate data from enum to association
    execute <<-SQL
      UPDATE transactions
      SET purchase_and_sale_agreement_type_id = purchase_and_sale_agreement_types.id
      FROM purchase_and_sale_agreement_types
      WHERE transactions.psa_type = purchase_and_sale_agreement_types.name
    SQL

    # Remove the enum column
    remove_column :transactions, :psa_type
  end
end
