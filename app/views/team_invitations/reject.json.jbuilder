json.message "Invitation rejected"

json.team_invitation do
  json.extract! @team_invitation, :id, :email, :role, :status, :created_at, :updated_at

  # Include team information
  json.team do
    json.id @team_invitation.team.id
    json.name @team_invitation.team.name
    json.logo @team_invitation.team.logo_url
  end

  # Include inviter information
  if @team_invitation.invited_by.present?
    json.inviter do
      json.id @team_invitation.invited_by.id
      json.name @team_invitation.invited_by.name
      json.email @team_invitation.invited_by.email
    end
  end
end
