class CreateTransactionCoordinators < ActiveRecord::Migration[8.0]
  def change
    create_table :transaction_coordinators, id: :uuid do |t|
      t.references :user, null: false, foreign_key: true, type: :uuid
      t.string :company_name
      t.string :name_of_individual
      t.text :what_counties_serve
      t.string :phone
      t.string :email
      t.string :website
      t.string :license
      t.text :socials

      t.timestamps
    end

    add_index :transaction_coordinators, :email
    add_index :transaction_coordinators, :license
  end
end
