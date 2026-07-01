class RemoveOAuthFieldsFromUsers < ActiveRecord::Migration[8.0]
  def change
    # Remove the index first
    remove_index :users, [ :provider, :uid ], if_exists: true

    # Then remove the columns
    remove_column :users, :provider, :string
    remove_column :users, :uid, :string

    # We don't want to remove the picture field from users yet
    # as it might be used elsewhere in the application
    # We'll keep it for now and update the application to use the connected account's picture
  end
end
