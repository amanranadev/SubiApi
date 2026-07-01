class BackfillCadetCommandsFromAddresses < ActiveRecord::Migration[8.0]
  def up
    used_commands_by_user = Hash.new { |h, k| h[k] = Set.new }

    Transaction.where.not(cadet_command: [ nil, "" ]).pluck(:user_id, :cadet_command).each do |user_id, command|
      used_commands_by_user[user_id] << command.downcase
    end

    Transaction.where.not(address: [ nil, "" ])
               .where(cadet_command: [ nil, "" ])
               .order(:created_at)
               .find_each do |transaction|
      command = Transaction.unique_pinpoint_command_for(
        user_id: transaction.user_id,
        address: transaction.address,
        exclude_transaction_id: transaction.id,
        used_commands: used_commands_by_user[transaction.user_id].to_a
      )
      next if command.blank?

      transaction.update_column(:cadet_command, command)
      used_commands_by_user[transaction.user_id] << command.downcase
    end
  end

  def down
    # No-op: commands can be regenerated from addresses.
  end
end
