class SubscriptionsController < ApplicationController
  before_action :authenticate_user
  skip_before_action :authenticate_user, only: [ :success, :cancel_checkout ]

  # GET /subscriptions
  def index
    @subscription_plans = SubscriptionPlan.all
    @current_plan = current_user.subscription_plan

    # Get pricing data from Stripe
    stripe_service = StripeService.new
    @plan_prices = {}

    @subscription_plans.each do |plan|
      begin
        price_data = stripe_service.get_price_for_plan(plan.name)
        @plan_prices[plan.name] = price_data if price_data
      rescue => e
        Rails.logger.warn "Failed to get price for plan #{plan.name}: #{e.message}"
      end
    end

    render :index, formats: :json
  end

  # POST /subscriptions/create_checkout_session
  def create_checkout_session
    validation_result = validate_plan_params
    return validation_result if validation_result

    stripe_service = StripeService.new

    begin
      # Check if user has an existing subscription
      existing_subscription = stripe_service.get_user_active_subscription(current_user)

      if existing_subscription
        if existing_subscription.cancel_at_period_end
          Rails.logger.info "User #{current_user.id} has canceled subscription, creating new subscription"
          session = stripe_service.create_checkout_session(
            current_user,
            @price_id,
            "#{request.base_url}/subscriptions/success",
            "#{request.base_url}/subscriptions/cancel"
          )

          render json: {
            session_id: session.id,
            url: session.url,
            is_update: false,
            is_reactivation: true,
            message: "Creating new subscription (reactivating from canceled plan)"
          }
        else
          begin
            billing_session = stripe_service.create_billing_portal_session(
              current_user,
              "#{request.base_url}/subscriptions"
            )

            render json: {
              url: billing_session.url,
              is_update: true,
              message: "Redirecting to billing portal to change your subscription"
            }
          rescue Stripe::StripeError => e
            if e.message.include?("Billing portal not configured")
              # Fallback: update existing subscription directly
              Rails.logger.warn "Billing portal not configured, updating existing subscription directly"
              begin
                updated_subscription = stripe_service.update_existing_subscription(existing_subscription, @price_id)

                render json: {
                  success: true,
                  is_update: true,
                  message: "Subscription updated successfully",
                  subscription_id: updated_subscription.id,
                  status: updated_subscription.status
                }
              rescue Stripe::StripeError => update_error
                Rails.logger.error "Failed to update existing subscription: #{update_error.message}"
                render json: {
                  error: "Failed to update subscription. Please contact support."
                }, status: :unprocessable_entity
              end
            else
              raise e
            end
          end
        end
      else
        # For new subscriptions, create checkout session
        session = stripe_service.create_checkout_session(
          current_user,
          @price_id,
          "#{request.base_url}/subscriptions/success",
          "#{request.base_url}/subscriptions/cancel"
        )

        render json: {
          session_id: session.id,
          url: session.url,
          is_update: false,
          message: "Creating new subscription"
        }
      end
    rescue Stripe::StripeError => e
      render json: { error: e.message }, status: :unprocessable_entity
    end
  end

  # POST /subscriptions/update_status
  def update_status
    validation_result = validate_plan_params
    return validation_result if validation_result

    stripe_service = StripeService.new

    begin
      # Check if user has an existing subscription
      existing_subscription = stripe_service.get_user_active_subscription(current_user)

      if existing_subscription
        # Update existing subscription directly
        updated_subscription = stripe_service.update_existing_subscription(existing_subscription, @price_id)

        render json: {
          success: true,
          message: "Subscription updated successfully",
          subscription_id: updated_subscription.id,
          status: updated_subscription.status,
          plan_name: @plan_name
        }
      else
        # For new subscriptions, create checkout session
        session = stripe_service.create_checkout_session(
          current_user,
          @price_id,
          "#{request.base_url}/subscriptions/success",
          "#{request.base_url}/subscriptions/cancel"
        )

        render json: {
          session_id: session.id,
          url: session.url,
          is_new_subscription: true,
          message: "Creating new subscription"
        }
      end
    rescue Stripe::StripeError => e
      render json: { error: e.message }, status: :unprocessable_entity
    end
  end

  # POST /subscriptions/cancel
  def cancel
    stripe_service = StripeService.new

    begin
      canceled_subscription = stripe_service.cancel_user_subscription(current_user)

      if canceled_subscription
        render json: {
          message: "Subscription cancelled successfully. You will have access until the end of your current billing period.",
          subscription_id: canceled_subscription.id,
          cancel_at_period_end: canceled_subscription.cancel_at_period_end
        }
      else
        current_user.update!(subscription_plan: SubscriptionPlan.free)
        render json: { message: "Subscription cancelled successfully" }
      end
    rescue Stripe::StripeError => e
      Rails.logger.error "Failed to cancel subscription: #{e.message}"
      render json: { error: "Failed to cancel subscription: #{e.message}" }, status: :unprocessable_entity
    rescue => e
      Rails.logger.error "Unexpected error cancelling subscription: #{e.message}"
      render json: { error: "Failed to cancel subscription" }, status: :internal_server_error
    end
  end

  # GET /subscriptions/billing_portal
  def billing_portal
    ensure_stripe_customer

    stripe_service = StripeService.new

    begin
      session = stripe_service.create_billing_portal_session(
        current_user,
        "#{request.base_url}/subscriptions"
      )

      render json: { url: session.url }
    rescue Stripe::StripeError => e
      if e.message.include?("Billing portal not configured")
        render json: {
          error: "Billing portal is not configured. Please contact support to manage your subscription.",
          details: "The billing portal needs to be configured in your Stripe dashboard."
        }, status: :service_unavailable
      else
        render json: { error: e.message }, status: :unprocessable_entity
      end
    end
  end

  # GET /subscriptions/success
  def success
    redirect_to "#{ENV['FRONTEND_URL']}/settings/subscription?subscription_success=true"
  end

  # GET /subscriptions/cancel
  def cancel_checkout
    redirect_to "#{ENV['FRONTEND_URL']}/settings/subscription?subscription_cancelled=true"
  end

  # GET /subscriptions/current
  # Optional query param: team_id - when present and user has no premium, returns team owner's plan if owner has active subscription (member has access via team)
  def current_subscription
    stripe_service = StripeService.new
    @has_access_via_team = false
    @trial_ends_at = current_user.trial_ends_at || (current_user.created_at + 30.days)
    @should_lock_workspace = false

    # Get detailed subscription information from Stripe
    @stripe_subscription_info = stripe_service.get_user_subscription_info(current_user)

    # Sync the database plan with Stripe data
    if @stripe_subscription_info && @stripe_subscription_info[:plan_name]

      if @stripe_subscription_info[:cancel_at_period_end]

        free_plan = SubscriptionPlan.find_by(name: SubscriptionPlan::FREE)
        if current_user.subscription_plan != free_plan
          Rails.logger.info "Syncing user #{current_user.id} plan to FREE (subscription canceled at period end)"
          current_user.update!(subscription_plan: free_plan)
        end
        @current_plan = free_plan
      else

        stripe_plan = SubscriptionPlan.find_by(name: @stripe_subscription_info[:plan_name])
        if stripe_plan && current_user.subscription_plan != stripe_plan
          Rails.logger.info "Syncing user #{current_user.id} plan from #{current_user.subscription_plan&.name} to #{stripe_plan.name}"
          current_user.update!(subscription_plan: stripe_plan)
        end
        @current_plan = stripe_plan
      end
    else
      # If no Stripe subscription, use the database plan (should be FREE)
      @current_plan = current_user.subscription_plan
    end

    # If user has no premium but is member of a team whose owner has premium, return owner's plan (effective access via team)
    if params[:team_id].present? && !premium_plan?(@current_plan)
      team = current_user.teams.find_by(id: params[:team_id])
      if team
        owner = team.owner
        if owner && premium_plan?(owner.subscription_plan)
          @current_plan = owner.subscription_plan
          @has_access_via_team = true
          @stripe_subscription_info = nil
        end
      end
    end

    has_valid_stripe_access =
      @stripe_subscription_info.present? &&
      [ "active", "trialing" ].include?(@stripe_subscription_info[:status])
    trial_expired = @trial_ends_at.present? && @trial_ends_at <= Time.current
    @should_lock_workspace =
      !@has_access_via_team &&
      !has_valid_stripe_access &&
      !premium_plan?(@current_plan) &&
      trial_expired

    render :current_subscription, formats: :json
  end

  # GET /subscriptions/billing_history
  def billing_history
    ensure_stripe_customer

    stripe_service = StripeService.new

    limit = validate_billing_history_limit(params[:limit])

    @billing_history = stripe_service.get_user_billing_history(current_user, limit)

    render json: {
      billing_history: @billing_history,
      total_count: @billing_history.length,
      limit: limit
    }
  rescue Stripe::StripeError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  private

  def validate_plan_params
    @plan_name = params[:plan_name]

    unless @plan_name.present?
      return render json: { error: "Invalid subscription plan" }, status: :bad_request
    end

    @plan = SubscriptionPlan.find_by(name: @plan_name)

    unless @plan
      return render json: { error: "Invalid subscription plan" }, status: :bad_request
    end

    ensure_stripe_customer

    @price_id = get_price_id_for_plan(@plan_name)

    unless @price_id
      return render json: { error: "Price ID not configured for this plan" }, status: :bad_request
    end

    nil
  end

  def validate_billing_history_limit(limit_param)
    limit = limit_param&.to_i || 50

    if limit < 1
      limit = 1
    elsif limit > 100
      limit = 100
    end

    limit
  end

  def ensure_stripe_customer
    return if current_user.stripe_customer_id.present?

    stripe_service = StripeService.new
    stripe_service.create_customer(current_user)
  end

  def get_price_id_for_plan(plan_name)
    case plan_name
    when SubscriptionPlan::PREMIUM_MONTHLY, SubscriptionPlan::PREMIUM_YEARLY
      # Use dynamic mapping from Stripe product
      stripe_service = StripeService.new
      prices = stripe_service.get_sub_premium_product_prices
      prices[plan_name]&.dig(:id)
    else
      nil
    end
  end

  def get_plan_features(plan_name)
    case plan_name
    when SubscriptionPlan::FREE
      [ "Basic features", "Limited transactions" ]
    when SubscriptionPlan::PREMIUM_MONTHLY
      [ "Unlimited transactions", "Advanced analytics", "Priority support", "Team collaboration", "AI document analysis", "Calendar integration" ]
    when SubscriptionPlan::PREMIUM_YEARLY
      [ "Unlimited transactions", "Advanced analytics", "Priority support", "Team collaboration", "AI document analysis", "Calendar integration", "Custom integrations", "2 months free" ]
    else
      []
    end
  end

  def premium_plan?(plan)
    plan.present? && [ SubscriptionPlan::PREMIUM_MONTHLY, SubscriptionPlan::PREMIUM_YEARLY ].include?(plan.name)
  end

  helper_method :get_plan_features
end
