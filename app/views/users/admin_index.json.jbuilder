# Admin view: Users organized by teams
json.users do
  # Users with teams
  json.withTeams @users.select { |u| u.teams.any? } do |user|
    json.partial! "users/user", user: user
    json.teams user.teams do |team|
      json.id team.id
      json.name team.name
      team_user = user.team_users.find { |tu| tu.team_id == team.id }
      json.role team_user&.role
    end
  end

  # Users without teams
  json.withoutTeams @users.select { |u| u.teams.empty? } do |user|
    json.partial! "users/user", user: user
    json.teams []
  end
end

# Teams with their members
json.teams @teams do |team|
  json.id team.id
  json.name team.name
  json.memberCount team.users.count
  json.members team.users do |user|
    json.partial! "users/user", user: user
    team_user = team.team_users.find { |tu| tu.user_id == user.id }
    json.role team_user&.role
  end
end

# Summary statistics
json.summary do
  json.totalUsers @pagy.count
  json.usersWithTeams @users.select { |u| u.teams.any? }.count
  json.usersWithoutTeams @users.select { |u| u.teams.empty? }.count
  json.totalTeams @teams.count
end

# Pagination metadata
json.pagination do
  json.page @pagy.page
  json.perPage @pagy.vars[:items]
  json.total @pagy.count
  json.totalPages @pagy.pages
  json.hasMore @pagy.page < @pagy.pages
end
