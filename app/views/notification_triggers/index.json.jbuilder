json.notification_triggers @notification_triggers do |trigger|
  json.partial! "notification_triggers/notification_trigger", notification_trigger: trigger
end

json.meta do
  json.total_count @notification_triggers.count
  json.team_id @team.id
  json.team_name @team.name
end
