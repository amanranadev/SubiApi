json.preferences @preferences do |preference|
  json.id preference.id
  json.notification_type preference.notification_type
  json.title preference.title
  json.description preference.description
  json.email_enabled preference.email_enabled
  json.sms_enabled preference.sms_enabled
  json.in_app_enabled preference.in_app_enabled
  json.push_enabled preference.push_enabled
  json.frequency preference.frequency
  json.frequency_display preference.frequency_display
  json.frequency_description preference.frequency_description
  json.enabled_methods preference.enabled_methods
  json.created_at preference.created_at
  json.updated_at preference.updated_at
end
