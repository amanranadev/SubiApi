class CreateUserChats < ActiveRecord::Migration[8.0]
  def change
    create_table :user_chats, id: :uuid, default: -> { "gen_random_uuid()" } do |t|
      t.references :user, null: false, foreign_key: true, type: :uuid
      t.string :title, null: false
      t.jsonb :messages, default: [], null: false
      t.integer :status, default: 0, null: false
      t.datetime :created_at, null: false
      t.datetime :updated_at, null: false
    end

    add_index :user_chats, :status
    add_index :user_chats, :created_at
  end
end
