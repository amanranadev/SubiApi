class AddStripePromotionCodeIdToWaitlistCustomers < ActiveRecord::Migration[8.0]
  def change
    add_column :waitlist_customers, :stripe_promotion_code_id, :string
  end
end
