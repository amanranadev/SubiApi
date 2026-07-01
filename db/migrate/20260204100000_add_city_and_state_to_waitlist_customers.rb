class AddCityAndStateToWaitlistCustomers < ActiveRecord::Migration[8.0]
  def change
    add_column :waitlist_customers, :city, :string, null: false, default: ""
    add_column :waitlist_customers, :state, :string, null: false, default: ""
  end
end
