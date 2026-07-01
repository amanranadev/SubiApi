# Extract team attributes
json.extract! @team, :id, :name, :description, :contact_email, :created_at, :updated_at

# Add camelCase versions of snake_case attributes
json.contactEmail @team.contact_email
json.createdAt @team.created_at
json.updatedAt @team.updated_at

# Add logo URL if logo is attached
json.logo @team.logo_url

# Add team role information for the current user
team_user = @team.team_users.find_by(user_id: current_user.id)
json.role team_user&.role

# Add team members information
json.members @team.team_users do |team_user|
  json.id team_user.user.id
  json.email team_user.user.email
  json.name team_user.user.name
  json.lastName team_user.user.last_name
  json.role team_user.role
  json.createdAt team_user.created_at
  json.avatar team_user.user.avatar.attached? ? team_user.user.avatar_url : team_user.user.connected_accounts.order(updated_at: :desc).first&.picture
end
