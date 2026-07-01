class CreateUserPhoneNumbers < ActiveRecord::Migration[8.0]
  def change
    create_table :user_phone_numbers, id: :uuid do |t|
      t.string :phone_number
      t.references :user, null: false, foreign_key: true, type: :uuid

      t.timestamps
    end
  end
end
