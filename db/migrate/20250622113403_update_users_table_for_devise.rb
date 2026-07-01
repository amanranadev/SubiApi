class UpdateUsersTableForDevise < ActiveRecord::Migration[8.0]
  def up
    # Rename password_digest to encrypted_password
    rename_column :users, :password_digest, :encrypted_password

    # Add reset password fields
    add_column :users, :reset_password_token, :string
    add_column :users, :reset_password_sent_at, :datetime
    add_index :users, :reset_password_token, unique: true

    # Add rememberable
    add_column :users, :remember_created_at, :datetime

    # Add trackable
    add_column :users, :sign_in_count, :integer, default: 0, null: false
    add_column :users, :current_sign_in_at, :datetime
    add_column :users, :last_sign_in_at, :datetime
    add_column :users, :current_sign_in_ip, :string
    add_column :users, :last_sign_in_ip, :string
  end

  def down
    # Remove trackable
    remove_column :users, :sign_in_count
    remove_column :users, :current_sign_in_at
    remove_column :users, :last_sign_in_at
    remove_column :users, :current_sign_in_ip
    remove_column :users, :last_sign_in_ip

    # Remove rememberable
    remove_column :users, :remember_created_at

    # Remove reset password fields
    remove_index :users, :reset_password_token
    remove_column :users, :reset_password_sent_at
    remove_column :users, :reset_password_token

    # Rename encrypted_password back to password_digest
    rename_column :users, :encrypted_password, :password_digest
  end
end
