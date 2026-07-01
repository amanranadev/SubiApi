class CreateWaitlistCustomers < ActiveRecord::Migration[8.0]
  def change
    create_table :waitlist_customers, id: :uuid do |t|
      t.string :name, null: false
      t.string :email, null: false
      t.string :phone_number, null: false
      t.string :address, null: false
      t.string :postal_code, null: false
      t.string :stripe_customer_id
      t.string :stripe_setup_intent_id
      t.string :stripe_payment_method_id
      t.string :selected_plan, null: false, default: "PREMIUM_MONTHLY"
      t.boolean :converted_to_user, default: false
      t.datetime :converted_at
      t.references :user, type: :uuid, foreign_key: true, null: true

      t.timestamps
    end

    add_index :waitlist_customers, :email, unique: true
    add_index :waitlist_customers, :stripe_customer_id, unique: true
  end
end
