class CreateConnectedAccounts < ActiveRecord::Migration[8.0]
  def change
    create_table :connected_accounts, id: :uuid do |t|
      t.references :user, null: false, foreign_key: true, type: :uuid
      t.string :provider, null: false
      t.string :uid, null: false
      t.json :auth_data
      t.string :picture

      t.timestamps
    end

    add_index :connected_accounts, [ :provider, :uid ], unique: true
  end
end
