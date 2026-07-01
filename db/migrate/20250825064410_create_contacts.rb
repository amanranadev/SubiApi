class CreateContacts < ActiveRecord::Migration[8.0]
  def change
    create_table :contacts, id: :uuid do |t|
      t.string :vendor_type
      t.string :company_name
      t.string :individual_name
      t.string :phone_number
      t.string :email
      t.string :website
      t.string :license
      t.text :notes
      t.boolean :is_favorite, default: false
      t.string :external_id
      t.string :external_provider
      t.references :user, null: false, foreign_key: true, type: :uuid

      t.timestamps
    end

    add_index :contacts, :vendor_type
    add_index :contacts, :is_favorite
    add_index :contacts, [ :external_id, :external_provider ], unique: true, where: "external_id IS NOT NULL AND external_provider IS NOT NULL"
    add_index :contacts, [ :user_id, :email ], unique: true, where: "email IS NOT NULL"
  end
end
