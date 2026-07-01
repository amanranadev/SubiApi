class TwilioSmsService
  def initialize
    unless credentials_available?
      Rails.logger.error "TwilioSmsService: Missing required credentials (account_sid, auth_token, phone_number)"
      raise "Twilio credentials not configured"
    end

    @client = Twilio::REST::Client.new(
      Rails.application.credentials.dig(:twilio, :account_sid) || ENV["TWILIO_SID"],
      Rails.application.credentials.dig(:twilio, :auth_token) || ENV["TWILIO_AUTH_TOKEN"]
    )
    @from_number = Rails.application.credentials.dig(:twilio, :phone_number) || ENV["TWILIO_PHONE_NUMBER"]
  end

  def send_sms(to_phone_number, message)
    return { success: false, error: "Message cannot be empty" } unless message.present?

    # Normalize phone number to E.164 format
    normalized_phone = normalize_phone_number(to_phone_number)

    unless normalized_phone.present?
      Rails.logger.error "Invalid phone number format: #{to_phone_number.inspect}"
      return { success: false, error: "Invalid phone number format: #{to_phone_number}" }
    end

    unless valid_phone_number?(normalized_phone)
      Rails.logger.error "Phone number failed validation after normalization: #{normalized_phone.inspect} (original: #{to_phone_number.inspect})"
      return { success: false, error: "Invalid phone number format" }
    end

    Rails.logger.info "Sending SMS to normalized phone number: #{normalized_phone} (original: #{to_phone_number.inspect})"

    begin
      response = @client.messages.create(
        from: @from_number,
        to: normalized_phone,
        body: message
      )

      Rails.logger.info "SMS sent successfully to #{normalized_phone}. SID: #{response.sid}"
      {
        success: true,
        message_sid: response.sid,
        status: response.status
      }
    rescue Twilio::REST::RestError => e
      Rails.logger.error "Twilio SMS error (#{e.code}): #{e.message} for phone number: #{normalized_phone} (original: #{to_phone_number.inspect})"
      {
        success: false,
        error: e.message,
        error_code: e.code
      }
    rescue => e
      Rails.logger.error "Unexpected error sending SMS: #{e.message}"
      {
        success: false,
        error: e.message
      }
    end
  end

  def send_notification_sms(user, notification_type, message_data)
    # Get phone number from user_phone_numbers association
    phone_number = user.user_phone_numbers.first&.phone_number
    return false unless phone_number.present?
    return false unless sms_enabled_for_user?(user, notification_type)

    # Check if this is a PSA processing notification by looking for PSA-specific fields
    trigger_type = if message_data[:status].present? || message_data[:filename].present? || message_data[:user_upload_id].present?
                     "psa_processing"
    else
                     map_preference_type_to_trigger_type(notification_type)
    end
    message = build_notification_message(trigger_type, message_data)
    send_sms(phone_number, message)
  end

  private

  def valid_phone_number?(phone_number)
    return false unless phone_number.present?

    # Basic phone number validation - should start with + and contain only digits
    phone_number.match?(/^\+\d{10,15}$/)
  end

  # Normalize phone number to E.164 format (+[country code][number])
  # Handles numbers stored as xxxxxxxxxx (10 digits) by adding +1 prefix
  def normalize_phone_number(phone_number)
    return nil unless phone_number.present?

    Rails.logger.info "📱 Normalizing phone number: #{phone_number.inspect} (class: #{phone_number.class})"

    # Convert to string and remove all non-digit characters except +
    cleaned = phone_number.to_s.gsub(/[^\d+]/, "").strip
    Rails.logger.info "📱 After cleaning: #{cleaned.inspect} (length: #{cleaned.length})"

    # If it already starts with +, validate and return if valid
    if cleaned.start_with?("+")
      # Check if it's valid E.164 format (10-15 digits after +)
      if cleaned.match?(/^\+\d{10,15}$/)
        # Additional validation: if it starts with +1, it must have exactly 11 digits total (+1 + 10 digits)
        if cleaned.start_with?("+1")
          if cleaned.length == 12  # +1 (2 chars) + 10 digits = 12 total
            Rails.logger.info "📱 Phone number already in valid E.164 format: #{cleaned}"
            return cleaned
          else
            Rails.logger.error "❌ Invalid US phone number format: #{cleaned} (length: #{cleaned.length}). US numbers must be +1 followed by exactly 10 digits (12 characters total including +1)"
            return nil
          end
        else
          # International number (not US)
          Rails.logger.info "📱 Phone number already in valid E.164 format: #{cleaned}"
          return cleaned
        end
      else
        Rails.logger.error "❌ Phone number starts with + but invalid format: #{cleaned} (original: #{phone_number.inspect}, length: #{cleaned.length}). Must be + followed by 10-15 digits"
        return nil
      end
    end

    # Handle US phone numbers stored as xxxxxxxxxx (10 digits)
    # Most common case: numbers saved as 10 digits without formatting
    if cleaned.length == 10
      # Validate it's actually 10 digits (not starting with 1, which would be country code)
      if cleaned.match?(/^\d{10}$/)
        # Assume US number, add +1 prefix
        normalized = "+1#{cleaned}"
        Rails.logger.info "📱 Normalized 10-digit US number: #{phone_number.inspect} → #{normalized}"
        normalized
      else
        Rails.logger.error "❌ Invalid 10-digit number format: #{cleaned} (contains non-digits)"
        nil
      end
    elsif cleaned.length == 11 && cleaned.start_with?("1")
      # US number with country code already (1xxxxxxxxxx), validate it has 10 more digits
      if cleaned.match?(/^1\d{10}$/)
        normalized = "+#{cleaned}"
        Rails.logger.info "📱 Normalized 11-digit US number: #{phone_number.inspect} → #{normalized}"
        normalized
      else
        Rails.logger.error "❌ Invalid 11-digit US number format: #{cleaned} (should be 1 followed by 10 digits)"
        nil
      end
    elsif cleaned.length >= 10 && cleaned.length <= 15
      # International number without +, add +
      # Note: This assumes international format, but we default to US for 10 digits above
      if cleaned.match?(/^\d+$/)
        normalized = "+#{cleaned}"
        Rails.logger.info "📱 Normalized international number: #{phone_number.inspect} → #{normalized}"
        normalized
      else
        Rails.logger.error "❌ Invalid international number format: #{cleaned} (contains non-digits)"
        nil
      end
    else
      Rails.logger.error "❌ Unable to normalize phone number: #{phone_number.inspect} (cleaned: #{cleaned}, length: #{cleaned.length}). Must be 10-15 digits"
      nil
    end
  end

  def sms_enabled_for_user?(user, notification_type)
    service = UserNotificationPreferenceService.new(user)
    service.sms_enabled_for?(notification_type)
  end

  def build_notification_message(notification_type, message_data)
    case notification_type
    when "transaction_due_date"
      build_transaction_due_message(message_data)
    when "task_completion"
      build_task_completion_message(message_data)
    when "document_upload"
      build_document_upload_message(message_data)
    when "team_activity"
      build_team_activity_message(message_data)
    when "psa_processing"
      build_psa_processing_message(message_data)
    else
      build_generic_message(message_data)
    end
  end

  def build_transaction_due_message(data)
    property_address = data[:property_address] || "Unknown Property"
    days_until_due = data[:days_until_due] || "unknown"

    "🏠 Subi Alert: Transaction due in #{days_until_due} days for #{property_address}. " \
    "Please check your dashboard for details."
  end

  def build_task_completion_message(data)
    task_name = data[:task_name] || "Task"
    completed_by = data[:completed_by] || "Team member"

    "✅ Subi Update: '#{task_name}' has been completed by #{completed_by}. " \
    "Check your dashboard for more details."
  end

  def build_document_upload_message(data)
    document_name = data[:document_name] || "Document"
    uploaded_by = data[:uploaded_by] || "Team member"

    "📄 Subi Alert: New document '#{document_name}' uploaded by #{uploaded_by}. " \
    "Check your dashboard to review."
  end

  def build_team_activity_message(data)
    activity_type = data[:activity_type] || "activity"
    team_name = data[:team_name] || "your team"

    "👥 Subi Update: New #{activity_type} in #{team_name}. " \
    "Check your dashboard for details."
  end

  def build_psa_processing_message(data)
    filename = data[:filename] || "your document"
    status = data[:status] || "processed"

    if status == "started"
      "📄 Subi: File processing has started for #{filename}. We'll notify you when it's complete."
    else
      "✅ Subi: File processing has completed for #{filename}. Your document is ready to review."
    end
  end

  def build_generic_message(data)
    title = data[:title] || "Notification"
    message = data[:message] || "You have a new notification"

    "🔔 Subi: #{title} - #{message}"
  end

  def map_preference_type_to_trigger_type(preference_type)
    case preference_type
    when "transaction_status_updates"
      "transaction_due_date" # Default to transaction_due_date for transaction_status_updates
    when "task_deadline_reminders"
      "task_completion"
    when "account_notifications"
      "team_activity" # Default to team_activity for account_notifications
    else
      preference_type # Return as-is if no mapping needed
    end
  end

  def credentials_available?
    sid = Rails.application.credentials.dig(:twilio, :account_sid) || ENV["TWILIO_SID"]
    auth_token = Rails.application.credentials.dig(:twilio, :auth_token) || ENV["TWILIO_AUTH_TOKEN"]
    phone_number = Rails.application.credentials.dig(:twilio, :phone_number) || ENV["TWILIO_PHONE_NUMBER"]

    sid.present? && auth_token.present? && phone_number.present?
  end
end
