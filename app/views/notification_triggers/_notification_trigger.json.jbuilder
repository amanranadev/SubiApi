json.id notification_trigger.id
json.team_id notification_trigger.team_id
json.team_notification_type_id notification_trigger.team_notification_type_id
json.trigger_type notification_trigger.trigger_type
json.trigger_condition notification_trigger.trigger_condition
json.is_active notification_trigger.is_active
json.priority notification_trigger.priority
json.description notification_trigger.description
json.created_at notification_trigger.created_at
json.updated_at notification_trigger.updated_at

if notification_trigger.team_notification_type
  json.team_notification_type do
    json.id notification_trigger.team_notification_type.id
    json.name notification_trigger.team_notification_type.name
    json.description notification_trigger.team_notification_type.description
  end
end
