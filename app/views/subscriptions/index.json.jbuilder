json.subscription_plans @subscription_plans do |plan|
  json.id plan.id
  json.name plan.name
  json.display_name plan.name.titleize

  price_data = @plan_prices[plan.name]
  if price_data && price_data.is_a?(Hash)
    json.price price_data[:amount]
    json.currency price_data[:currency]
    json.interval price_data[:interval]
    json.interval_count price_data[:interval_count]
    json.stripe_price_id price_data[:id]
  else
    json.price nil
    json.currency nil
    json.interval nil
    json.interval_count nil
    json.stripe_price_id nil
  end

  json.features get_plan_features(plan.name)
end

json.current_plan do
  if @current_plan
    json.id @current_plan.id
    json.name @current_plan.name
    json.display_name @current_plan.name.titleize

    price_data = @plan_prices[@current_plan.name]
    if price_data && price_data.is_a?(Hash)
      json.price price_data[:amount]
      json.currency price_data[:currency]
      json.interval price_data[:interval]
      json.interval_count price_data[:interval_count]
      json.stripe_price_id price_data[:id]
    else
      json.price nil
      json.currency nil
      json.interval nil
      json.interval_count nil
      json.stripe_price_id nil
    end

    json.features get_plan_features(@current_plan.name)
  else
    json.nil
  end
end
