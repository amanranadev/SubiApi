json.array! @team_invitations do |team_invitation|
  json.extract! team_invitation, :id, :email, :role, :status, :created_at, :updated_at

  # Include team information
  json.team do
    json.id team_invitation.team.id
    json.name team_invitation.team.name
    json.logo team_invitation.team.logo_url
  end

  # Include inviter information
  if team_invitation.invited_by.present?
    json.inviter do
      json.id team_invitation.invited_by.id
      json.name team_invitation.invited_by.name
      json.email team_invitation.invited_by.email
    end
  end

  # Include user information if the invitation has been accepted
  if team_invitation.user.present?
    json.user do
      json.id team_invitation.user.id
      json.name team_invitation.user.name
      json.email team_invitation.user.email
    end
  end
end
