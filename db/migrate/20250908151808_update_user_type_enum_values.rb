class UpdateUserTypeEnumValues < ActiveRecord::Migration[8.0]
  def up
    # The enum values are already correct in the database (0=agent, 1=transaction_coordinator, 2=both)
    # We just need to ensure the enum definition in the model matches
    # No data migration needed since team_coordinator was value 1 and transaction_coordinator is also value 1
  end

  def down
    # If we need to rollback, we would need to handle any users with user_type = 2 (both)
    # For now, we'll set them back to agent (0) as a safe fallback
    User.where(user_type: 2).update_all(user_type: 0)
  end
end
