json.array! @teams do |team|
  json.extract! team, :id, :name, :description, :contact_email, :created_at, :updated_at

  # Add camelCase versions of snake_case attributes
  json.contactEmail team.contact_email
  json.createdAt team.created_at
  json.updatedAt team.updated_at

  # Add logo URL if logo is attached
  json.logo team.logo_url

  # Add team role information
  team_user = team.team_users.find_by(user_id: current_user.id)
  json.role team_user&.role
end
