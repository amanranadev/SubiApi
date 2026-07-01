json.current_plan do
  if @current_plan
    json.id @current_plan.id
    json.name @current_plan.name
    json.display_name @current_plan.name.titleize
    # Use Stripe data for pricing when available, fallback to database
    if @stripe_subscription_info
      json.price @stripe_subscription_info[:price_amount]
      json.currency @stripe_subscription_info[:price_currency]
      json.interval @stripe_subscription_info[:price_interval]
      json.interval_count @stripe_subscription_info[:price_interval_count]
      json.formatted_price @stripe_subscription_info[:formatted_price]
    else
      json.price @current_plan.respond_to?(:price) ? @current_plan.price : nil
      json.interval @current_plan.respond_to?(:interval) ? @current_plan.interval : nil
    end
    json.features get_plan_features(@current_plan.name)
  else
    json.nil
  end
end

json.has_access_via_team @has_access_via_team == true
json.should_lock_workspace @should_lock_workspace == true
json.trial_ends_at @trial_ends_at&.to_i

json.stripe_subscription do
  if @stripe_subscription_info
    json.id @stripe_subscription_info[:id]
    json.status @stripe_subscription_info[:status]
    json.current_period_start @stripe_subscription_info[:current_period_start]
    json.current_period_end @stripe_subscription_info[:current_period_end]
    json.cancel_at_period_end @stripe_subscription_info[:cancel_at_period_end]
    json.price_id @stripe_subscription_info[:price_id]
    json.plan_name @stripe_subscription_info[:plan_name]
    # Enhanced billing information from Stripe
    json.price_amount @stripe_subscription_info[:price_amount]
    json.price_currency @stripe_subscription_info[:price_currency]
    json.price_interval @stripe_subscription_info[:price_interval]
    json.price_interval_count @stripe_subscription_info[:price_interval_count]
    json.formatted_price @stripe_subscription_info[:formatted_price]
    json.created_at @stripe_subscription_info[:created_at]
    json.trial_end @stripe_subscription_info[:trial_end]
    json.canceled_at @stripe_subscription_info[:canceled_at]
  else
    json.nil
  end
end
