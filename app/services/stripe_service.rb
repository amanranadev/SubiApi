class StripeService
  ACCESSIBLE_SUBSCRIPTION_STATUSES = [ "active", "trialing" ].freeze

  def initialize
    Stripe.api_key = Rails.application.credentials.dig(:stripe, :secret_key)

    unless Stripe.api_key.present?
      Rails.logger.warn "Stripe API key is not configured"
    end
  end

  def get_user_subscription_info(user)
    return nil unless user.stripe_customer_id.present?

    begin
      subscriptions = Stripe::Subscription.list(
        customer: user.stripe_customer_id,
        status: "all",
        limit: 10
      )

      subscription = subscriptions.data.find do |item|
        ACCESSIBLE_SUBSCRIPTION_STATUSES.include?(item.status)
      end

      return nil unless subscription

      price_id = subscription.items.data.first.price.id
      plan_name = get_plan_name_from_price_id(price_id)

      price = Stripe::Price.retrieve(price_id)

      {
        id: subscription.id,
        status: subscription.status,
        plan_name: plan_name,
        current_period_start: subscription.current_period_start,
        current_period_end: subscription.current_period_end,
        cancel_at_period_end: subscription.cancel_at_period_end,
        price_id: price_id,
        price_amount: price.unit_amount,
        price_currency: price.currency,
        price_interval: price.recurring&.interval,
        price_interval_count: price.recurring&.interval_count,
        formatted_price: format_price(price.unit_amount, price.currency),
        created_at: subscription.created,
        trial_end: subscription.trial_end,
        canceled_at: subscription.canceled_at
      }
    rescue Stripe::StripeError => e
      Rails.logger.error "Failed to get subscription info for user #{user.id}: #{e.message}"
      nil
    end
  end

  def cancel_user_subscription(user)
    return nil unless user.stripe_customer_id.present?

    begin
      subscription = get_user_active_subscription(user)

      unless subscription
        Rails.logger.warn "No active subscription found for user #{user.id}"
        return nil
      end

      canceled_subscription = Stripe::Subscription.update(
        subscription.id,
        { cancel_at_period_end: true }
      )

      Rails.logger.info "Subscription #{subscription.id} canceled at period end for user #{user.id}"

      free_plan = SubscriptionPlan.find_by(name: "FREE")
      if free_plan
        user.update!(subscription_plan: free_plan)
        Rails.logger.info "Updated user #{user.id} plan to FREE"
      end

      canceled_subscription
    rescue Stripe::StripeError => e
      Rails.logger.error "Failed to cancel subscription for user #{user.id}: #{e.message}"
      raise e
    end
  end

  def get_price_id_for_plan(plan_name)
    case plan_name
    when SubscriptionPlan::PREMIUM_MONTHLY, SubscriptionPlan::PREMIUM_YEARLY
      # Use dynamic mapping from Stripe product
      prices = get_sub_premium_product_prices
      prices[plan_name]&.dig(:id)
    else
      nil
    end
  end



  def get_price_for_plan(plan_name)
    # Check if Stripe is properly configured
    unless Stripe.api_key.present?
      Rails.logger.warn "Stripe API key not configured, skipping price retrieval"
      return nil
    end

    case plan_name
    when SubscriptionPlan::PREMIUM_MONTHLY, SubscriptionPlan::PREMIUM_YEARLY
      # Use dynamic pricing from Stripe product
      prices = get_sub_premium_product_prices
      result = prices[plan_name]

      if result
        result
      else
        # Fallback to credentials-based approach
        Rails.logger.warn "Dynamic pricing failed for #{plan_name}, trying credentials fallback"
        price_id = get_price_id_for_plan_fallback(plan_name)
        if price_id
          Rails.cache.fetch("stripe_price_#{price_id}", expires_in: 1.hour) do
            begin
              price = Stripe::Price.retrieve(price_id)
              {
                id: price.id,
                amount: price.unit_amount,
                currency: price.currency,
                interval: price.recurring&.interval,
                interval_count: price.recurring&.interval_count
              }
            rescue Stripe::StripeError => e
              Rails.logger.error "Failed to retrieve Stripe price: #{e.message}"
              nil
            end
          end
        else
          Rails.logger.warn "No price ID found for #{plan_name} in fallback"
          nil
        end
      end
    else
      nil
    end
  end

  def get_sub_premium_product_prices
    # Fetch the "sub premium" product and its associated prices
    unless Stripe.api_key.present?
      Rails.logger.warn "Stripe API key not configured, cannot fetch product prices"
      return {}
    end

    Rails.cache.fetch("stripe_sub_premium_prices", expires_in: 1.hour) do
      begin
        # First, find the "sub premium" product
        products = Stripe::Product.list(limit: 100)
        sub_premium_product = products.data.find { |p| p.name.downcase.include?("sub premium") || p.name.downcase.include?("subi premium") }

        if sub_premium_product
          # Get all prices for this product
          prices = Stripe::Price.list(product: sub_premium_product.id, active: true)

          # Map prices to our plan structure
          price_map = {}
          prices.data.each do |price|
            if price.recurring
              case price.recurring.interval
              when "month"
                price_map[SubscriptionPlan::PREMIUM_MONTHLY] = {
                  id: price.id,
                  amount: price.unit_amount,
                  currency: price.currency,
                  interval: price.recurring.interval,
                  interval_count: price.recurring.interval_count,
                  product_id: sub_premium_product.id,
                  product_name: sub_premium_product.name
                }
              when "year"
                price_map[SubscriptionPlan::PREMIUM_YEARLY] = {
                  id: price.id,
                  amount: price.unit_amount,
                  currency: price.currency,
                  interval: price.recurring.interval,
                  interval_count: price.recurring.interval_count,
                  product_id: sub_premium_product.id,
                  product_name: sub_premium_product.name
                }
              end
            end
          end

          price_map
        else
          Rails.logger.warn "Sub Premium product not found in Stripe"
          {}
        end
      rescue Stripe::StripeError => e
        Rails.logger.error "Failed to retrieve Stripe product/prices: #{e.message}"
        {}
      rescue => e
        Rails.logger.error "Unexpected error in get_sub_premium_product_prices: #{e.message}"
        {}
      end
    end
  end



  def get_customer(stripe_customer_id)
    Stripe::Customer.retrieve(stripe_customer_id)
  rescue Stripe::StripeError => e
    Rails.logger.error "Stripe customer retrieval failed: #{e.message}"
    nil
  end

  def create_subscription(user, price_id)
    customer = get_customer(user.stripe_customer_id)
    return nil unless customer

    # Check for existing active subscriptions
    existing_subscription = get_user_active_subscription(user)

    if existing_subscription
      # Update existing subscription instead of creating a new one
      update_existing_subscription(existing_subscription, price_id)
    else
      # Create new subscription
      subscription = Stripe::Subscription.create({
        customer: customer.id,
        items: [ { price: price_id } ],
        payment_behavior: "default_incomplete",
        payment_settings: { save_default_payment_method: "on_subscription" },
        expand: [ "latest_invoice.payment_intent" ]
      })

      subscription
    end
  rescue Stripe::StripeError => e
    Rails.logger.error "Stripe subscription creation failed: #{e.message}"
    raise e
  end

  def get_user_active_subscription(user)
    return nil unless user.stripe_customer_id.present?

    # Get all subscriptions for the customer
    subscriptions = Stripe::Subscription.list({
      customer: user.stripe_customer_id,
      status: "all",
      limit: 10
    })

    subscriptions.data.find do |subscription|
      ACCESSIBLE_SUBSCRIPTION_STATUSES.include?(subscription.status)
    end
  rescue Stripe::StripeError => e
    Rails.logger.error "Failed to get user active subscription: #{e.message}"
    nil
  end



  def get_user_billing_history(user, limit = 50)
    return [] unless user.stripe_customer_id.present?

    # Get invoices for the customer
    invoices = Stripe::Invoice.list({
      customer: user.stripe_customer_id,
      limit: limit,
      expand: [ "data.subscription", "data.payment_intent", "data.payment_intent.payment_method" ]
    })

    billing_history = []
    invoices.data.each do |invoice|
      # Get subscription details if available
      subscription_info = nil
      if invoice.subscription
        subscription = invoice.subscription
        plan_name = get_plan_name_from_price_id(subscription.items.data.first.price.id)
        subscription_info = {
          id: subscription.id,
          status: subscription.status,
          plan_name: plan_name
        }
      end

              payment_intent_info = nil
        payment_method_info = nil
        if invoice.payment_intent
        payment_intent = invoice.payment_intent
        payment_intent_info = {
          id: payment_intent.id,
          status: payment_intent.status,
          payment_method_types: payment_intent.payment_method_types,
          last_payment_error: payment_intent.last_payment_error&.message
        }


        if payment_intent.payment_method
          payment_method = payment_intent.payment_method
          payment_method_info = {
            id: payment_method.id,
            type: payment_method.type,
            card: {
              brand: payment_method.card.brand,
              last4: payment_method.card.last4
            },
            billing_details: {
              name: payment_method.billing_details.name
            }
          }
        end
        end

      # Format invoice data
      invoice_data = {
        id: invoice.id,
        number: invoice.number,
        amount_due: invoice.amount_due,
        amount_paid: invoice.amount_paid,
        amount_remaining: invoice.amount_remaining,
        currency: invoice.currency,
        status: invoice.status,
        created: invoice.created,
        due_date: invoice.due_date,
        period_start: invoice.period_start,
        period_end: invoice.period_end,
        formatted_amount_due: format_price(invoice.amount_due, invoice.currency),
        formatted_amount_paid: format_price(invoice.amount_paid, invoice.currency),
        subscription: subscription_info,
        payment_intent: payment_intent_info,
        payment_method: payment_method_info,
        line_items: invoice.lines.data.map do |line|
          {
            description: line.description,
            amount: line.amount,
            currency: line.currency,
            quantity: line.quantity,
            formatted_amount: format_price(line.amount, line.currency),
            period_start: line.period&.start,
            period_end: line.period&.end,
            is_proration: line.proration || false
          }
        end,
        total_line_items: invoice.lines.data.length,
        has_prorations: invoice.lines.data.any? { |line| line.proration },
        invoice_type: determine_invoice_type(invoice)
      }

      billing_history << invoice_data
    end

    billing_history
  rescue Stripe::StripeError => e
    Rails.logger.error "Failed to get user billing history: #{e.message}"
    []
  end

  def update_existing_subscription(subscription, new_price_id)
    # Get the current subscription item
    current_item = subscription.items.data.first

    # Calculate proration date (immediate)
    proration_date = Time.now.to_i

    # Update the subscription with the new price and proper proration
    updated_subscription = Stripe::Subscription.update(
      subscription.id,
      {
        items: [
          {
            id: current_item.id,
            price: new_price_id
          }
        ],
        proration_behavior: "create_prorations",
        proration_date: proration_date,
        billing_cycle_anchor: "now"
      }
    )

    Rails.logger.info "Updated existing subscription #{subscription.id} to price #{new_price_id} with proration"

    updated_subscription
  rescue Stripe::StripeError => e
    Rails.logger.error "Failed to update existing subscription: #{e.message}"
    raise e
  end

  def cancel_old_subscriptions(user, keep_subscription_id = nil)
    # Get all active subscriptions for the user
    subscriptions = Stripe::Subscription.list({
      customer: user.stripe_customer_id,
      status: "active"
    })

    canceled_count = 0
    subscriptions.data.each do |subscription|
      # Skip the subscription we want to keep
      next if keep_subscription_id && subscription.id == keep_subscription_id

      Rails.logger.info "Canceling old subscription #{subscription.id} for user #{user.id}"
      subscription.cancel_at_period_end
      canceled_count += 1
    end

    Rails.logger.info "Canceled #{canceled_count} old subscriptions for user #{user.id}"
    canceled_count
  rescue Stripe::StripeError => e
    Rails.logger.error "Failed to cancel old subscriptions: #{e.message}"
    raise e
  end

  def cancel_subscription(subscription_id)
    subscription = Stripe::Subscription.retrieve(subscription_id)
    subscription.cancel_at_period_end
    subscription
  rescue Stripe::StripeError => e
    Rails.logger.error "Stripe subscription cancellation failed: #{e.message}"
    raise e
  end

  def reactivate_subscription(subscription_id)
    subscription = Stripe::Subscription.retrieve(subscription_id)
    subscription.cancel_at_period_end = false
    subscription.save
    subscription
  rescue Stripe::StripeError => e
    Rails.logger.error "Stripe subscription reactivation failed: #{e.message}"
    raise e
  end

  def get_subscription(subscription_id)
    Stripe::Subscription.retrieve(subscription_id)
  rescue Stripe::StripeError => e
    Rails.logger.error "Stripe subscription retrieval failed: #{e.message}"
    nil
  end

  def create_checkout_session(user, price_id, success_url, cancel_url)
    # Check if user has an existing subscription for proration
    existing_subscription = get_user_active_subscription(user)

    checkout_params = {
      customer: user.stripe_customer_id,
      payment_method_types: [ "card" ],
      line_items: [ {
        price: price_id,
        quantity: 1
      } ],
      mode: "subscription",
      success_url: success_url,
      cancel_url: cancel_url,
      metadata: {
        user_id: user.id
      }
    }

    # If there's an existing subscription, add subscription_data for proration
    if existing_subscription
      checkout_params[:subscription_data] = {
        trial_from_plan: false,
        metadata: {
          replacing_subscription: existing_subscription.id
        }
      }
      Rails.logger.info "Creating checkout session for subscription change (replacing #{existing_subscription.id})"
    else
      Rails.logger.info "Creating checkout session for new subscription"
    end

    Stripe::Checkout::Session.create(checkout_params)
  rescue Stripe::StripeError => e
    Rails.logger.error "Stripe checkout session creation failed: #{e.message}"
    raise e
  end

  def create_billing_portal_session(user, return_url)
    Stripe::BillingPortal::Session.create({
      customer: user.stripe_customer_id,
      return_url: return_url
    })
  rescue Stripe::StripeError => e
    Rails.logger.error "Stripe billing portal session creation failed: #{e.message}"

    # Handle specific configuration error
    if e.message.include?("No configuration provided") && e.message.include?("test mode")
      Rails.logger.error "Stripe Billing Portal not configured in test mode. Please configure it at: https://dashboard.stripe.com/test/settings/billing/portal"
      raise Stripe::StripeError.new("Billing portal not configured. Please contact support.")
    elsif e.message.include?("No configuration provided") && e.message.include?("live mode")
      Rails.logger.error "Stripe Billing Portal not configured in live mode. Please configure it at: https://dashboard.stripe.com/settings/billing/portal"
      raise Stripe::StripeError.new("Billing portal not configured. Please contact support.")
    else
      raise e
    end
  end

  def handle_webhook(event)
    case event.type
    when "customer.subscription.created"
      handle_subscription_created(event.data.object)
    when "customer.subscription.updated"
      handle_subscription_updated(event.data.object)
    when "customer.subscription.deleted"
      handle_subscription_deleted(event.data.object)
    when "invoice.payment_succeeded"
      handle_payment_succeeded(event.data.object)
    when "invoice.payment_failed"
      handle_payment_failed(event.data.object)
    when "setup_intent.succeeded"
      handle_setup_intent_succeeded(event.data.object)
    end
  end

  def create_customer(user)
    return if user.stripe_customer_id.present?

    begin
      customer = Stripe::Customer.create(
        email: user.email,
        name: user.name,
        metadata: {
          user_id: user.id
        }
      )

      user.update!(stripe_customer_id: customer.id)
      Rails.logger.info "Created Stripe customer #{customer.id} for user #{user.id}"
  rescue Stripe::StripeError => e
    Rails.logger.error "Failed to create Stripe customer for user #{user.id}: #{e.message}"
    raise e
  end
  end

  # Waitlist Customer Methods

  def create_waitlist_customer(waitlist_customer)
    customer = Stripe::Customer.create(
      email: waitlist_customer.email,
      name: waitlist_customer.name,
      phone: waitlist_customer.phone_number,
      address: {
        line1: waitlist_customer.address,
        postal_code: waitlist_customer.postal_code
      },
      metadata: {
        waitlist_customer_id: waitlist_customer.id,
        source: "waitlist",
        selected_plan: waitlist_customer.selected_plan
      }
    )

    waitlist_customer.update!(stripe_customer_id: customer.id)
    Rails.logger.info "Created Stripe customer #{customer.id} for waitlist customer #{waitlist_customer.id}"
    customer
  rescue Stripe::StripeError => e
    Rails.logger.error "Failed to create Stripe customer for waitlist customer #{waitlist_customer.id}: #{e.message}"
    raise e
  end

  def create_setup_intent(stripe_customer_id, plan_name)
    price_id = get_price_id_for_plan(plan_name)

    setup_intent = Stripe::SetupIntent.create(
      customer: stripe_customer_id.to_s,
      payment_method_types: [ "card" ],
      metadata: {
        price_id: price_id,
        plan_name: plan_name,
        source: "waitlist"
      }
    )

    Rails.logger.info "Created Setup Intent #{setup_intent.id} for customer #{stripe_customer_id}"
    setup_intent
  rescue Stripe::StripeError => e
    Rails.logger.error "Failed to create Setup Intent for customer #{stripe_customer_id}: #{e.message}"
    raise e
  end

  def handle_setup_intent_succeeded(setup_intent)
    customer_id = setup_intent.customer
    waitlist_customer = WaitlistCustomer.find_by(stripe_customer_id: customer_id)

    if waitlist_customer
      waitlist_customer.update!(
        stripe_setup_intent_id: setup_intent.id,
        stripe_payment_method_id: setup_intent.payment_method
      )
      Rails.logger.info "Updated waitlist customer #{waitlist_customer.id} with setup intent #{setup_intent.id}"
    else
      Rails.logger.warn "No waitlist customer found for Stripe customer #{customer_id}"
    end
  rescue => e
    Rails.logger.error "Error in handle_setup_intent_succeeded: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")
  end

  def validate_promo_code(code)
    return nil if code.blank?

    # Search for active promotion codes matching the provided code
    promotion_codes = Stripe::PromotionCode.list(
      code: code,
      active: true,
      limit: 1
    )

    return nil if promotion_codes.data.empty?

    promo = promotion_codes.data.first
    coupon = promo.coupon

    # Check if coupon is still valid
    return nil unless coupon.valid

    # Build discount info
    discount_info = {
      promotion_code_id: promo.id,
      code: promo.code,
      coupon_id: coupon.id,
      name: coupon.name,
      valid: true
    }

    # Determine discount type and amount
    if coupon.percent_off
      discount_info[:discount_type] = "percent"
      discount_info[:percent_off] = coupon.percent_off
      discount_info[:formatted_discount] = "#{coupon.percent_off.to_i}% off"
    elsif coupon.amount_off
      discount_info[:discount_type] = "fixed"
      discount_info[:amount_off] = coupon.amount_off
      discount_info[:currency] = coupon.currency
      discount_info[:formatted_discount] = format_price(coupon.amount_off, coupon.currency) + " off"
    end

    # Duration info
    discount_info[:duration] = coupon.duration
    discount_info[:duration_in_months] = coupon.duration_in_months if coupon.duration == "repeating"

    Rails.logger.info "Validated promo code '#{code}': #{discount_info[:formatted_discount]}"
    discount_info
  rescue Stripe::StripeError => e
    Rails.logger.error "Error validating promo code '#{code}': #{e.message}"
    nil
  end

  private

  def handle_subscription_created(subscription)
    user = User.find_by(stripe_customer_id: subscription.customer)
    return unless user

    Rails.logger.info "Processing subscription created webhook for subscription #{subscription.id}"

    begin
        price_id = subscription.items.data.first.price.id

        cancel_old_subscriptions(user, subscription.id)

        plan_name = get_plan_name_from_price_id(price_id)

        plan = SubscriptionPlan.find_by(name: plan_name)
        if plan
          user.update!(subscription_plan: plan)
          Rails.logger.info "Updated user subscription to #{plan.name}"
        else
          Rails.logger.warn "Could not find plan for name: #{plan_name}"
        end
    rescue => e
      Rails.logger.error "Error in handle_subscription_created: #{e.message}"
      Rails.logger.error e.backtrace.join("\n")
    end
  end

  def handle_subscription_updated(subscription)
    user = User.find_by(stripe_customer_id: subscription.customer)
    return unless user

    Rails.logger.info "Processing subscription updated webhook for subscription #{subscription.id}, status: #{subscription.status}"

    begin
      if subscription.status == "active"
        price_id = subscription.items.data.first.price.id
        plan_name = get_plan_name_from_price_id(price_id)
        plan = SubscriptionPlan.find_by(name: plan_name)
        if plan
          user.update!(subscription_plan: plan)
          Rails.logger.info "Updated user subscription to #{plan.name}"
        else
          Rails.logger.warn "Could not find plan for price ID: #{price_id}"
        end
      elsif subscription.status == "canceled" || subscription.status == "unpaid"
        previous_plan = user.subscription_plan
        user.update!(subscription_plan: SubscriptionPlan.free)
        Rails.logger.info "Updated user subscription to FREE (canceled/unpaid)"

        send_subscription_cancelled_email(user, subscription)
      end
    rescue => e
      Rails.logger.error "Error in handle_subscription_updated: #{e.message}"
      Rails.logger.error e.backtrace.join("\n")
    end
  end

  def handle_subscription_deleted(subscription)
    user = User.find_by(stripe_customer_id: subscription.customer)
    return unless user

    previous_plan = user.subscription_plan
    user.update!(subscription_plan: SubscriptionPlan.free)
    Rails.logger.info "Updated user subscription to FREE (deleted)"

    send_subscription_cancelled_email(user, subscription)
  end

  def handle_payment_succeeded(invoice)
    Rails.logger.info "Payment succeeded for invoice: #{invoice.id}"
  end

  def handle_payment_failed(invoice)
    Rails.logger.warn "Payment failed for invoice: #{invoice.id}"
  end

  def get_plan_name_from_price_id(price_id)
    prices = get_sub_premium_product_prices

    # Find the plan name by price ID
    plan_name = prices.find { |plan, price_data| price_data && price_data[:id] == price_id }&.first

    if plan_name
      plan_name
    else
      Rails.logger.warn "No plan found for price ID: #{price_id}, using fallback"
      stripe_credentials = Rails.application.credentials.stripe || {
        premium_monthly_price_id: ENV["STRIPE_PREMIUM_MONTHLY_PRICE_ID"],
        premium_yearly_price_id: ENV["STRIPE_PREMIUM_YEARLY_PRICE_ID"]
      }
      if stripe_credentials[:premium_monthly_price_id].present? || stripe_credentials[:premium_yearly_price_id].present?
        case price_id
        when stripe_credentials[:premium_monthly_price_id]
          SubscriptionPlan::PREMIUM_MONTHLY
        when stripe_credentials[:premium_yearly_price_id]
          SubscriptionPlan::PREMIUM_YEARLY
        else
          SubscriptionPlan::FREE
        end
      else
        SubscriptionPlan::FREE
      end
    end
  rescue => e
    Rails.logger.error "Error in get_plan_name_from_price_id: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")
    SubscriptionPlan::FREE
  end

  private

  def format_price(amount, currency)
    return nil unless amount && currency

    # Convert cents to dollars
    dollars = amount / 100.0

    # Format based on currency
    case currency.downcase
    when "usd"
      "$#{dollars}"
    when "eur"
      "€#{dollars}"
    when "gbp"
      "£#{dollars}"
    else
      "#{dollars} #{currency.upcase}"
    end
  end

  def determine_invoice_type(invoice)
    # Check if this is a proration invoice
    if invoice.lines.data.any? { |line| line.proration }
      return "proration"
    end

    # Check if this is a trial invoice
    if invoice.lines.data.any? { |line| line.period&.start && line.period&.end }
      return "subscription"
    end

    # Check if this is a one-time charge
    if invoice.lines.data.length == 1 && !invoice.lines.data.first.period
      return "one_time"
    end

    # Default
    "subscription"
  end

  def send_subscription_cancelled_email(user, subscription)
    begin
      subscription_data = {
        subscription_id: subscription.id,
        status: subscription.status,
        current_period_end: subscription.current_period_end,
        cancel_at_period_end: subscription.cancel_at_period_end
      }

      SubscriptionMailer.subscription_cancelled(user, subscription_data).deliver_now
      Rails.logger.info "Sent subscription cancellation email to user #{user.id}"
    rescue => e
      Rails.logger.error "Failed to send subscription cancellation email to user #{user.id}: #{e.message}"
    end
  end
end
