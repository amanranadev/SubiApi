class CreateSmsResponses < ActiveRecord::Migration[8.0]
  def change
    create_table :sms_responses, id: :uuid do |t|
      t.references :user, null: false, foreign_key: true, type: :uuid
      t.string :message_sid
      t.string :from_phone
      t.string :to_phone
      t.text :message_body
      t.json :media_urls
      t.datetime :received_at

      t.timestamps
    end
  end
end
