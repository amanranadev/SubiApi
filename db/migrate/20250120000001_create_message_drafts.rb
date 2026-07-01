class CreateMessageDrafts < ActiveRecord::Migration[8.0]
  def change
    create_table :message_drafts, id: :uuid do |t|
      t.references :user, null: false, foreign_key: true, type: :uuid
      t.uuid :contact_id
      t.uuid :transaction_id
      t.string :recipient_name, null: false
      t.string :recipient_email
      t.string :recipient_phone
      t.string :message_type, null: false
      t.text :subject
      t.text :body, null: false
      t.string :status, default: "pending", null: false
      t.datetime :expires_at
      t.string :recipient_type

      t.timestamps
    end

    add_index :message_drafts, :contact_id
    add_index :message_drafts, :transaction_id
    add_index :message_drafts, :status
    add_index :message_drafts, :expires_at
  end
end
