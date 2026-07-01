# Twilio Configuration
# This initializer sets up Twilio SDK configuration for SMS notifications
# It prioritizes Rails credentials first, then falls back to environment variables

Rails.application.config.after_initialize do
  begin
    # Check for Rails credentials first, then fall back to environment variables
    twilio_sid = Rails.application.credentials.dig(:twilio, :account_sid) || ENV["TWILIO_SID"]
    twilio_auth_token = Rails.application.credentials.dig(:twilio, :auth_token) || ENV["TWILIO_AUTH_TOKEN"]
    twilio_phone_number = Rails.application.credentials.dig(:twilio, :phone_number) || ENV["TWILIO_PHONE_NUMBER"]

    if twilio_sid.present? && twilio_auth_token.present? && twilio_phone_number.present?
      if Rails.application.credentials.dig(:twilio, :account_sid).present?
        Rails.logger.info("Twilio SMS service is configured and available using Rails credentials")
      else
        Rails.logger.info("Twilio SMS service is configured and available using environment variables")
      end
    else
      Rails.logger.warn("Twilio SMS service is not available - missing credentials")
      Rails.logger.warn("Please set either Rails credentials (twilio.account_sid, twilio.auth_token, twilio.phone_number) or environment variables (TWILIO_SID, TWILIO_AUTH_TOKEN, TWILIO_PHONE_NUMBER)")
    end
  rescue => e
    Rails.logger.error("Error configuring Twilio: #{e.message}")
    Rails.logger.warn("Twilio SMS service is not available - error loading credentials")
  end
end
