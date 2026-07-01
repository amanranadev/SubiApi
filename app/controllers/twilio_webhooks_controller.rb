class TwilioWebhooksController < ApplicationController
  def sms_response
    begin
      unless valid_twilio_signature?
        Rails.logger.warn "Invalid Twilio webhook signature"
        return render json: { error: "Invalid signature" }, status: :unauthorized
      end

      sms_data = extract_sms_data

      Rails.logger.info "Received SMS response: #{sms_data.inspect}"

      result = process_sms_response(sms_data)

      if result[:success]
        Rails.logger.info "SMS response processed successfully: #{result[:message]}"
        render json: { status: "success", message: result[:message] }
      else
        Rails.logger.error "Failed to process SMS response: #{result[:error]}"
        render json: { status: "error", error: result[:error] }, status: :unprocessable_entity
      end

    rescue => e
      Rails.logger.error "Error processing Twilio webhook: #{e.message}"
      Rails.logger.error e.backtrace.join("\n")
      render json: { status: "error", error: "Internal server error" }, status: :internal_server_error
    end
  end

  private

  def valid_twilio_signature?
    signature = request.headers["X-Twilio-Signature"]
    return false unless signature.present?

    webhook_url = request.url

    body = request.body.read

    begin
      validator = Twilio::Security::RequestValidator.new(twilio_auth_token)
      validator.validate(webhook_url, body, signature)
    rescue => e
      Rails.logger.error "Twilio signature validation error: #{e.message}"
      false
    end
  end

  def extract_sms_data
    {
      message_sid: params[:MessageSid],
      from: params[:From],
      to: params[:To],
      body: params[:Body],
      num_media: params[:NumMedia],
      media_urls: extract_media_urls,
      received_at: Time.current
    }
  end

  def extract_media_urls
    media_urls = []
    num_media = params[:NumMedia].to_i

    (0...num_media).each do |i|
      media_url = params["MediaUrl#{i}"]
      media_content_type = params["MediaContentType#{i}"]
      media_urls << {
        url: media_url,
        content_type: media_content_type
      }
    end

    media_urls
  end

  def process_sms_response(sms_data)
    begin
      user = find_user_by_phone_number(sms_data[:from])

      if user.nil?
        Rails.logger.warn "No user found for phone number: #{sms_data[:from]}"
        return { success: false, error: "User not found" }
      end

      sms_response = create_sms_response_record(user, sms_data)

      process_sms_content(user, sms_data, sms_response)

      { success: true, message: "SMS response processed successfully" }

    rescue => e
      Rails.logger.error "Error processing SMS response: #{e.message}"
      { success: false, error: e.message }
    end
  end

  def find_user_by_phone_number(phone_number)
    User.joins(:user_phone_numbers)
        .where(user_phone_numbers: { phone_number: phone_number })
        .first
  end

  def create_sms_response_record(user, sms_data)
    SmsResponse.create!(
      user: user,
      message_sid: sms_data[:message_sid],
      from_phone: sms_data[:from],
      to_phone: sms_data[:to],
      message_body: sms_data[:body],
      media_urls: sms_data[:media_urls],
      received_at: sms_data[:received_at]
    )
  end

  def process_sms_content(user, sms_data, sms_response)
    service = SmsResponseService.new(sms_response)
    service.process
  end

  def twilio_auth_token
    Rails.application.credentials.dig(:twilio, :auth_token) || ENV["TWILIO_AUTH_TOKEN"]
  end
end
