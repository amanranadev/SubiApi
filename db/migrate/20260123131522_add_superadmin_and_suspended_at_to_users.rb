class AddSuperadminAndSuspendedAtToUsers < ActiveRecord::Migration[8.0]
  def change
    # Add is_superadmin column if it doesn't exist
    unless column_exists?(:users, :is_superadmin)
      add_column :users, :is_superadmin, :boolean, default: false, null: false
      add_index :users, :is_superadmin
    end

    # Add suspended_at column if it doesn't exist
    unless column_exists?(:users, :suspended_at)
      add_column :users, :suspended_at, :datetime
    end
  end
end
