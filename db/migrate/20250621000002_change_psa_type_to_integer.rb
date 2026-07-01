class ChangePsaTypeToInteger < ActiveRecord::Migration[8.0]
  def up
    # Create a temporary column to store the integer values
    add_column :transactions, :psa_type_int, :integer

    # Map the string values to integers
    execute <<-SQL
      UPDATE transactions
      SET psa_type_int = CASE psa_type
        WHEN 'RESIDENTIAL' THEN 0
        WHEN 'VACANT_LAND' THEN 1
        WHEN 'MANUFACTURED_HOME_LEASED_LAND' THEN 2
        WHEN 'CONDOMINIUM' THEN 3
        ELSE NULL
      END
    SQL

    # Remove the string column
    remove_column :transactions, :psa_type

    # Add the integer column with the same name
    add_column :transactions, :psa_type, :integer

    # Copy the values from the temporary column
    execute <<-SQL
      UPDATE transactions
      SET psa_type = psa_type_int
    SQL

    # Remove the temporary column
    remove_column :transactions, :psa_type_int
  end

  def down
    # Create a temporary column to store the string values
    add_column :transactions, :psa_type_str, :string

    # Map the integer values back to strings
    execute <<-SQL
      UPDATE transactions
      SET psa_type_str = CASE psa_type
        WHEN 0 THEN 'RESIDENTIAL'
        WHEN 1 THEN 'VACANT_LAND'
        WHEN 2 THEN 'MANUFACTURED_HOME_LEASED_LAND'
        WHEN 3 THEN 'CONDOMINIUM'
        ELSE NULL
      END
    SQL

    # Remove the integer column
    remove_column :transactions, :psa_type

    # Add the string column with the same name
    add_column :transactions, :psa_type, :string

    # Copy the values from the temporary column
    execute <<-SQL
      UPDATE transactions
      SET psa_type = psa_type_str
    SQL

    # Remove the temporary column
    remove_column :transactions, :psa_type_str
  end
end
