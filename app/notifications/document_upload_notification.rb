class DocumentUploadNotification < Noticed::Event
  deliver_by :email, mailer: "NotificationMailer", method: :trigger_notification, if: :email_notifications_enabled?
  deliver_by :sms, class: "SmsDeliveryMethod", if: :sms_notifications_enabled?

  def email_notifications_enabled?
    notification_type = UserNotificationPreferenceService.map_trigger_type_to_notification_type("document_upload")
    preference_service = UserNotificationPreferenceService.new(recipient)
    preference_service.email_enabled_for?(notification_type)
  end

  def sms_notifications_enabled?
    notification_type = UserNotificationPreferenceService.map_trigger_type_to_notification_type("document_upload")
    preference_service = UserNotificationPreferenceService.new(recipient)
    preference_service.sms_enabled_for?(notification_type)
  end

  def message
    "New documents have been uploaded in the last #{params[:notification_data][:conditions]['hours_since'] || 24} hours."
  end

  def url
    "#{ENV['FRONTEND_URL']}/user_uploads"
  end
end
