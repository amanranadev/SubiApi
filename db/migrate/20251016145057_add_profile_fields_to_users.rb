class AddProfileFieldsToUsers < ActiveRecord::Migration[8.0]
  def change
    add_column :users, :license_number, :string
    add_column :users, :brokerage_name, :string
    add_column :users, :managing_broker, :string
    add_column :users, :phone_number, :string
    add_column :users, :website, :string
  end
end
