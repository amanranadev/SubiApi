class RemoveTokenFromTeamInvitations < ActiveRecord::Migration[8.0]
  def change
    remove_column :team_invitations, :token, :string
  end
end
