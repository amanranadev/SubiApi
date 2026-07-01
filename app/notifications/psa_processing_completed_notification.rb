class PsaProcessingCompletedNotification < Noticed::Event
  deliver_by :email, class: "EmailDeliveryMethod", mailer: "PsaProcessingMailer", method: :processing_completed, if: :email_notifications_enabled?
  deliver_by :sms, class: "SmsDeliveryMethod", if: :sms_notifications_enabled?

  def email_notifications_enabled?(_arg = nil)
    user = begin
      recipient
    rescue NoMethodError, NameError
      params[:recipient] || params["recipient"] || params[:user] || params["user"]
    end

    return false unless user

    notification_type = "transaction_status_updates"
    preference_service = UserNotificationPreferenceService.new(user)
    preference_service.email_enabled_for?(notification_type)
  end

  def sms_notifications_enabled?(_arg = nil)
    user = begin
      recipient
    rescue NoMethodError, NameError
      params[:recipient] || params["recipient"] || params[:user] || params["user"]
    end
    return false unless user

    notification_type = "transaction_status_updates"
    preference_service = UserNotificationPreferenceService.new(user)
    preference_service.sms_enabled_for?(notification_type)
  end

  def in_app_notifications_enabled?(_arg = nil)
    user = begin
      recipient
    rescue NoMethodError, NameError
      params[:recipient] || params["recipient"] || params[:user] || params["user"]
    end
    return false unless user

    notification_type = "transaction_status_updates"
    preference_service = UserNotificationPreferenceService.new(user)
    preference_service.in_app_enabled_for?(notification_type)
  end

  def message
    filename = params[:filename] || params["filename"] || "your document"
    "File processing has completed for #{filename}. Your document is ready to review."
  end
end
