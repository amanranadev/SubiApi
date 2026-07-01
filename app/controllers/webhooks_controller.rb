class WebhooksController < ApplicationController
  skip_before_action :authenticate_user

  # POST /webhooks/stripe
  def stripe
    payload = request.body.read
    sig_header = request.env["HTTP_STRIPE_SIGNATURE"]
    endpoint_secret = Rails.application.credentials.dig(:stripe, :webhook_secret)

    unless endpoint_secret.present?
      Rails.logger.error "Stripe webhook secret not configured"
      return render json: { error: "Webhook secret not configured" }, status: :internal_server_error
    end

    begin
      event = Stripe::Webhook.construct_event(
        payload, sig_header, endpoint_secret
      )
    rescue JSON::ParserError => e
      Rails.logger.error "Invalid payload: #{e.message}"
      return render json: { error: "Invalid payload" }, status: :bad_request
    rescue Stripe::SignatureVerificationError => e
      Rails.logger.error "Invalid signature: #{e.message}"
      return render json: { error: "Invalid signature" }, status: :bad_request
    end

    # Handle the event
    stripe_service = StripeService.new
    stripe_service.handle_webhook(event)

    render json: { received: true }
  rescue => e
    Rails.logger.error "Webhook error: #{e.message}"
    render json: { error: "Webhook error" }, status: :internal_server_error
  end
end
