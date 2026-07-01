class SubscriptionMailer < ApplicationMailer
  def subscription_cancelled(user, subscription_data = {})
    @user = user
    @subscription_data = subscription_data
    @current_plan = user.subscription_plan

    mail(
      to: user.email,
      subject: "Your Subi Premium subscription has been cancelled"
    )
  end

  def subscription_updated(user, subscription_data = {})
    @user = user
    @subscription_data = subscription_data
    @current_plan = user.subscription_plan

    mail(
      to: user.email,
      subject: "Your Subi Premium subscription has been updated"
    )
  end

  def subscription_created(user, subscription_data = {})
    @user = user
    @subscription_data = subscription_data
    @current_plan = user.subscription_plan

    mail(
      to: user.email,
      subject: "Welcome to Subi Premium!"
    )
  end
end
