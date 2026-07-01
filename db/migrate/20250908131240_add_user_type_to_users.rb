class AddUserTypeToUsers < ActiveRecord::Migration[8.0]
  def change
    add_column :users, :user_type, :integer, default: 0, null: false
    add_index :users, :user_type
  end
end
