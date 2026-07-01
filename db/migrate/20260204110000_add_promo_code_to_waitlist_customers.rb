class AddPromoCodeToWaitlistCustomers < ActiveRecord::Migration[8.0]
  def change
    add_column :waitlist_customers, :promo_code, :string
  end
end
