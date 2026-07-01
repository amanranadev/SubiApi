class AddInvitedByToTeamInvitations < ActiveRecord::Migration[8.0]
  def change
    add_column :team_invitations, :invited_by_id, :uuid
    add_index :team_invitations, :invited_by_id
    add_foreign_key :team_invitations, :users, column: :invited_by_id
  end
end
