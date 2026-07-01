class WaitlistCustomersController < ApplicationController
  skip_before_action :authenticate_user, only: [ :create, :pricing, :validate_promo_code ]

  def create
    @waitlist_customer = WaitlistCustomer.new(waitlist_params)

    if @waitlist_customer.save
      stripe_service = StripeService.new

      # Create Stripe customer
      customer = stripe_service.create_waitlist_customer(@waitlist_customer)

      setup_intent = stripe_service.create_setup_intent(
        customer.id.to_s,
        @waitlist_customer.selected_plan
      )

      unless setup_intent.client_secret.present?
        Rails.logger.error "SetupIntent created but client_secret missing for waitlist customer #{@waitlist_customer.id}"
        @waitlist_customer.destroy
        return render json: {
          success: false,
          errors: [ "Payment setup failed. Please try again." ],
          stripe_error: "Missing client_secret from Stripe"
        }, status: :internal_server_error
      end

      render json: {
        success: true,
        client_secret: setup_intent.client_secret,
        customer_id: customer.id,
        waitlist_customer_id: @waitlist_customer.id,
        message: "Successfully joined the waitlist"
      }, status: :created
    else
      render json: {
        success: false,
        errors: @waitlist_customer.errors.full_messages,
        field_errors: @waitlist_customer.errors.to_hash
      }, status: :unprocessable_entity
    end
  rescue Stripe::StripeError => e
    Rails.logger.error "Stripe error during waitlist signup: #{e.message}"

    # Clean up the waitlist customer if Stripe fails
    @waitlist_customer&.destroy if @waitlist_customer&.persisted?

    render json: {
      success: false,
      errors: [ "Payment processing error. Please try again." ],
      stripe_error: e.message
    }, status: :internal_server_error
  end

  def pricing
    stripe_service = StripeService.new
    prices = stripe_service.get_sub_premium_product_prices

    monthly_price = prices[WaitlistCustomer::PREMIUM_MONTHLY]
    yearly_price = prices[WaitlistCustomer::PREMIUM_YEARLY]

    render json: {
      success: true,
      plans: [
        {
          name: WaitlistCustomer::PREMIUM_MONTHLY,
          label: "Monthly",
          price: monthly_price ? monthly_price[:amount] : nil,
          formatted_price: monthly_price ? format_price(monthly_price[:amount], monthly_price[:currency]) : nil,
          interval: "month"
        },
        {
          name: WaitlistCustomer::PREMIUM_YEARLY,
          label: "Yearly",
          price: yearly_price ? yearly_price[:amount] : nil,
          formatted_price: yearly_price ? format_price(yearly_price[:amount], yearly_price[:currency]) : nil,
          interval: "year"
        }
      ]
    }
  rescue Stripe::StripeError => e
    Rails.logger.error "Stripe error fetching pricing: #{e.message}"
    render json: {
      success: false,
      errors: [ "Unable to fetch pricing information" ]
    }, status: :internal_server_error
  end

  def validate_promo_code
    code = params[:code]&.strip&.upcase

    if code.blank?
      render json: {
        success: false,
        errors: [ "Promo code is required" ]
      }, status: :unprocessable_entity
      return
    end

    stripe_service = StripeService.new
    promo_info = stripe_service.validate_promo_code(code)

    if promo_info
      render json: {
        success: true,
        promo: promo_info
      }
    else
      render json: {
        success: false,
        errors: [ "Invalid or expired promo code" ]
      }, status: :unprocessable_entity
    end
  rescue Stripe::StripeError => e
    Rails.logger.error "Stripe error validating promo code: #{e.message}"
    render json: {
      success: false,
      errors: [ "Unable to validate promo code" ]
    }, status: :internal_server_error
  end

  private

  def waitlist_params
    params.require(:waitlist_customer).permit(
      :name,
      :email,
      :phone_number,
      :address,
      :city,
      :state,
      :postal_code,
      :selected_plan,
      :promo_code
    )
  end

  def format_price(amount, currency)
    return nil unless amount && currency

    dollars = amount / 100.0
    case currency.downcase
    when "usd" then "$#{format("%.2f", dollars)}"
    when "eur" then "€#{format("%.2f", dollars)}"
    when "gbp" then "£#{format("%.2f", dollars)}"
    else "#{format("%.2f", dollars)} #{currency.upcase}"
    end
  end
end
