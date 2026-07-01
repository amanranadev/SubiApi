class SmsDeliveryMethod < Noticed::DeliveryMethod
  def deliver
    if Rails.env.development?
      Rails.logger.info "Skipping SMS notification in development mode"
      return
    end

    unless recipient_has_phone_number?
      Rails.logger.info "Skipping SMS notification: recipient #{recipient.id} has no phone number"
      return
    end

    unless sms_enabled_for_user?
      Rails.logger.info "Skipping SMS notification: SMS disabled for user #{recipient.id} and notification type #{map_notification_to_preference_type}"
      return
    end

    begin
      result = send_sms_notification

      phone_number = recipient.is_a?(User) ? recipient.user_phone_numbers.first&.phone_number : recipient.phone_number

      if result[:success]
        Rails.logger.info "SMS notification sent successfully to #{phone_number}. SID: #{result[:message_sid]}"
      else
        Rails.logger.error "Failed to send SMS notification to #{phone_number}: #{result[:error]}"
      end
    rescue => e
      Rails.logger.error "Error sending SMS notification: #{e.message}"
      Rails.logger.error e.backtrace.join("\n")
    end
  end

  private

  def recipient_has_phone_number?
    # For User model, check user_phone_numbers association
    if recipient.is_a?(User)
      recipient.user_phone_numbers.first&.phone_number.present?
    else
      # For other models, check if they have a phone_number method
      recipient.respond_to?(:phone_number) && recipient.phone_number.present?
    end
  end

  def sms_enabled_for_user?
    return false unless recipient.respond_to?(:user_notification_preference_v2s)

    notification_type = map_notification_to_preference_type

    service = UserNotificationPreferenceService.new(recipient)
    service.sms_enabled_for?(notification_type)
  end

  def map_notification_to_preference_type
    case notification.class.name
    when "TransactionDueDateNotification"
      "transaction_status_updates"
    when "TaskCompletionNotification"
      "task_deadline_reminders"
    when "DocumentUploadNotification"
      "transaction_status_updates"
    when "TeamActivityNotification"
      "account_notifications"
    when "PsaProcessingStartedNotification", "PsaProcessingCompletedNotification"
      "transaction_status_updates"
    else
      "account_notifications" # Default fallback
    end
  end

  def send_sms_notification
    twilio_service = TwilioSmsService.new

    message_data = extract_message_data

    twilio_service.send_notification_sms(
      recipient,
      map_notification_to_preference_type,
      message_data
    )
  end

  def extract_message_data
    # Extract relevant data based on notification type
    case notification.class.name
    when "TransactionDueDateNotification"
      extract_transaction_due_data
    when "TaskCompletionNotification"
      extract_task_completion_data
    when "DocumentUploadNotification"
      extract_document_upload_data
    when "TeamActivityNotification"
      extract_team_activity_data
    when "PsaProcessingStartedNotification", "PsaProcessingCompletedNotification"
      extract_psa_processing_data
    else
      extract_generic_data
    end
  end

  def extract_transaction_due_data
    {
      property_address: notification.params[:property_address],
      days_until_due: notification.params[:days_until_due],
      transaction_id: notification.params[:transaction_id]
    }
  end

  def extract_task_completion_data
    {
      task_name: notification.params[:task_name],
      completed_by: notification.params[:completed_by] || notification.params[:user]&.name,
      task_id: notification.params[:task_id]
    }
  end

  def extract_document_upload_data
    {
      document_name: notification.params[:document_name] || notification.params[:filename],
      uploaded_by: notification.params[:uploaded_by] || notification.params[:user]&.name,
      document_id: notification.params[:document_id]
    }
  end

  def extract_team_activity_data
    {
      activity_type: notification.params[:activity_type],
      team_name: notification.params[:team]&.name || notification.params[:team_name],
      activity_id: notification.params[:activity_id]
    }
  end

  def extract_psa_processing_data
    {
      filename: notification.params[:filename] || "your document",
      user_upload_id: notification.params[:user_upload_id],
      status: notification.class.name.include?("Started") ? "started" : "completed"
    }
  end

  def extract_generic_data
    {
      title: notification.params[:title] || notification.class.name.demodulize.humanize,
      message: notification.params[:message] || "You have a new notification",
      user: notification.params[:user]&.name
    }
  end
end
