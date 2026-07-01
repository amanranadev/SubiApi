class TransactionDueDateNotification < Noticed::Event
  deliver_by :email, mailer: "NotificationMailer", method: :trigger_notification, if: :email_notifications_enabled?
  deliver_by :sms, class: "SmsDeliveryMethod", if: :sms_notifications_enabled?

  def email_notifications_enabled?
    notification_type = UserNotificationPreferenceService.map_trigger_type_to_notification_type("transaction_due_date")
    preference_service = UserNotificationPreferenceService.new(recipient)
    preference_service.email_enabled_for?(notification_type)
  end

  def sms_notifications_enabled?
    notification_type = UserNotificationPreferenceService.map_trigger_type_to_notification_type("transaction_due_date")
    preference_service = UserNotificationPreferenceService.new(recipient)
    preference_service.sms_enabled_for?(notification_type)
  end

  def message
    "You have transactions with upcoming due dates in the next #{params[:notification_data][:conditions]['days_ahead'] || 7} days."
  end

  def url
    "#{ENV['FRONTEND_URL']}/transactions"
  end
end
