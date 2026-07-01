class SmsResponseService
  def initialize(sms_response)
    @sms_response = sms_response
    @user = sms_response.user
  end

  def process
    case determine_response_type
    when :unsubscribe
      handle_unsubscribe
    when :subscribe
      handle_subscribe
    when :help
      handle_help
    when :status
      handle_status_request
    when :transaction_inquiry
      handle_transaction_inquiry
    else
      handle_general_response
    end
  end

  private

  def determine_response_type
    message = @sms_response.message_body.strip.downcase

    case message
    when /^(stop|unsubscribe|quit|end|cancel)$/
      :unsubscribe
    when /^(start|subscribe|yes|opt.?in)$/
      :subscribe
    when /^(help|info|commands|menu)$/
      :help
    when /^(status|my.?status|account)$/
      :status
    when /^(transaction|deal|property|listing).*\d+/
      :transaction_inquiry
    else
      :general
    end
  end

  def handle_unsubscribe
    @user.user_notification_preference_v2s.update_all(sms_enabled: false)

    send_response("You have been unsubscribed from SMS notifications. Reply START to resubscribe.")

    Rails.logger.info "User #{@user.id} unsubscribed from SMS notifications via SMS"
  end

  def handle_subscribe
    @user.user_notification_preference_v2s.update_all(sms_enabled: true)

    send_response("You have been subscribed to SMS notifications. Reply STOP to unsubscribe.")

    Rails.logger.info "User #{@user.id} subscribed to SMS notifications via SMS"
  end

  def handle_help
    help_message = "Subi SMS Commands:\n" \
                  "• STOP - Unsubscribe from SMS\n" \
                  "• START - Subscribe to SMS\n" \
                  "• STATUS - Check your account status\n" \
                  "• HELP - Show this message\n" \
                  "• Reply with transaction ID for details"

    send_response(help_message)
  end

  def handle_status_request
    # Get user's current notification preferences
    preferences = @user.user_notification_preference_v2s

    sms_enabled_count = preferences.where(sms_enabled: true).count
    total_preferences = preferences.count

    # Get recent transaction count
    recent_transactions = @user.transactions.where(created_at: 30.days.ago..).count

    status_message = "Account Status:\n" \
                    "• SMS Notifications: #{sms_enabled_count}/#{total_preferences} enabled\n" \
                    "• Recent Transactions: #{recent_transactions} (30 days)\n" \
                    "• Phone: #{@user.phone_number}\n" \
                    "• Reply HELP for commands"

    send_response(status_message)
  end

  def handle_transaction_inquiry
    # Extract potential transaction ID from message
    transaction_id = extract_transaction_id(@sms_response.message_body)

    if transaction_id
      transaction = @user.transactions.find_by(id: transaction_id)

      if transaction
        send_transaction_details(transaction)
      else
        send_response("Transaction #{transaction_id} not found. Please check the ID and try again.")
      end
    else
      # Show recent transactions
      recent_transactions = @user.transactions.recent.limit(5)

      if recent_transactions.any?
        message = "Recent Transactions:\n"
        recent_transactions.each do |tx|
          message += "• #{tx.id}: #{tx.property_address}\n"
        end
        message += "Reply with transaction ID for details"
      else
        message = "No recent transactions found."
      end

      send_response(message)
    end
  end

  def handle_general_response
    # Log the response for potential follow-up
    Rails.logger.info "General SMS response from user #{@user.id}: #{@sms_response.message_body}"

    # Send a generic acknowledgment
    send_response("Thank you for your message. Reply HELP for available commands or contact support for assistance.")
  end

  def extract_transaction_id(message)
    # Look for UUID patterns or numeric IDs
    uuid_pattern = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i
    numeric_pattern = /\b(\d+)\b/

    # Try UUID first
    uuid_match = message.match(uuid_pattern)
    return uuid_match[0] if uuid_match

    # Try numeric ID
    numeric_match = message.match(numeric_pattern)
    return numeric_match[1] if numeric_match

    nil
  end

  def send_transaction_details(transaction)
    message = "Transaction Details:\n" \
              "• ID: #{transaction.id}\n" \
              "• Property: #{transaction.property_address}\n" \
              "• Status: #{transaction.status}\n" \
              "• Created: #{transaction.created_at.strftime('%m/%d/%Y')}\n" \
              "• Reply HELP for more commands"

    send_response(message)
  end

  def send_response(message)
    return unless @user.phone_number.present?

    twilio_service = TwilioSmsService.new
    result = twilio_service.send_sms(@user.phone_number, message)

    if result[:success]
      Rails.logger.info "SMS response sent to #{@user.phone_number}"
    else
      Rails.logger.error "Failed to send SMS response: #{result[:error]}"
    end
  end
end
