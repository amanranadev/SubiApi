# frozen_string_literal: true

class AddContextTransactionIdToUserChats < ActiveRecord::Migration[8.0]
  def up
    add_column :user_chats, :context_transaction_id, :uuid, null: true unless column_exists?(:user_chats, :context_transaction_id)
  end

  def down
    remove_column :user_chats, :context_transaction_id, :uuid if column_exists?(:user_chats, :context_transaction_id)
  end
end
