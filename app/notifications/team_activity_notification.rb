class TeamActivityNotification < Noticed::Event
  deliver_by :email, mailer: "NotificationMailer", method: :trigger_notification, if: :email_notifications_enabled?
  deliver_by :sms, class: "SmsDeliveryMethod", if: :sms_notifications_enabled?

  def email_notifications_enabled?
    notification_type = UserNotificationPreferenceService.map_trigger_type_to_notification_type("team_activity")
    preference_service = UserNotificationPreferenceService.new(recipient)
    preference_service.email_enabled_for?(notification_type)
  end

  def sms_notifications_enabled?
    notification_type = UserNotificationPreferenceService.map_trigger_type_to_notification_type("team_activity")
    preference_service = UserNotificationPreferenceService.new(recipient)
    preference_service.sms_enabled_for?(notification_type)
  end

  def message
    "There has been activity in your team in the last #{params[:notification_data][:conditions]['hours_since'] || 24} hours."
  end

  def url
    "#{ENV['FRONTEND_URL']}/teams/#{params[:notification_data][:team_id]}"
  end
end
