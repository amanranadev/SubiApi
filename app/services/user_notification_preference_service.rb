class UserNotificationPreferenceService
  def initialize(user)
    @user = user
  end

  # Check if user has email notifications enabled for a specific notification type
  def email_enabled_for?(notification_type)
    preference = get_preference_for(notification_type)
    return true if preference.nil? # Default to enabled if no preference exists

    preference.email_enabled?
  end

  # Check if user has SMS notifications enabled for a specific notification type
  def sms_enabled_for?(notification_type)
    preference = get_preference_for(notification_type)
    return false if preference.nil? # Default to disabled if no preference exists

    preference.sms_enabled?
  end

  # Check if user has in-app notifications enabled for a specific notification type
  def in_app_enabled_for?(notification_type)
    preference = get_preference_for(notification_type)
    return true if preference.nil? # Default to enabled if no preference exists

    preference.in_app_enabled?
  end

  # Check if user has push notifications enabled for a specific notification type
  def push_enabled_for?(notification_type)
    preference = get_preference_for(notification_type)
    return false if preference.nil? # Default to disabled if no preference exists

    preference.push_enabled?
  end

  # Get the frequency setting for a specific notification type
  def frequency_for(notification_type)
    preference = get_preference_for(notification_type)
    return "realTime" if preference.nil? # Default to real-time if no preference exists

    preference.frequency
  end

  # Check if notification should be sent based on frequency and timing
  def should_send_notification?(notification_type, last_sent_at = nil)
    frequency = frequency_for(notification_type)
    last_sent = last_sent_at || last_notification_sent_at(notification_type)

    case frequency
    when "realTime"
      # For real-time, add a cooldown to prevent duplicate sends within 24 hours
      should_send_real_time?(last_sent)
    when "dailyDigest"
      should_send_daily_digest?(last_sent)
    when "weeklyDigest"
      should_send_weekly_digest?(last_sent)
    else
      true # Default to sending
    end
  end

  def should_send_real_time?(last_sent_at)
    return true if last_sent_at.nil?

    # Don't send the same notification within 24 hours
    hours_since_last = (Time.current - last_sent_at) / 1.hour
    hours_since_last >= 24
  end

  # Get all enabled delivery methods for a notification type
  def enabled_methods_for(notification_type)
    preference = get_preference_for(notification_type)
    return [ "Email", "In-App" ] if preference.nil? # Default methods

    preference.enabled_methods
  end

  # Get the last time a notification was sent for a notification type
  def last_notification_sent_at(notification_type)
    preference = get_preference_for(notification_type)
    return nil if preference.nil?

    preference.last_notification_sent_at
  end

  # Update the last time a notification was sent for a notification type
  def update_last_notification_sent_at(notification_type, sent_at = Time.current)
    preference = get_preference_for(notification_type)
    return false if preference.nil?

    preference.update_column(:last_notification_sent_at, sent_at)
    true
  end

  # Map trigger types to notification types
  def self.map_trigger_type_to_notification_type(trigger_type)
    case trigger_type
    when "transaction_due_date"
      "transaction_status_updates"
    when "task_completion"
      "task_deadline_reminders"
    when "document_upload"
      "transaction_status_updates"
    when "team_activity"
      "account_notifications"
    else
      "account_notifications" # Default fallback
    end
  end

  private

  def get_preference_for(notification_type)
    @user.user_notification_preference_v2s.find_by(notification_type: notification_type)
  end

  def should_send_daily_digest?(last_sent_at)
    return true if last_sent_at.nil?

    # Send daily digest if it hasn't been sent today at the scheduled time
    # Scheduled times: 8 AM (hour 8) or 2 PM (hour 14) - matching cron schedule
    current_time = Time.current
    last_sent = last_sent_at.is_a?(String) ? Time.parse(last_sent_at) : last_sent_at
    today_start = current_time.beginning_of_day

    # Check if we're past 8 AM - if so, check if we've sent at 8 AM today
    if current_time.hour >= 8
      eight_am_today = today_start + 8.hours
      sent_at_8am_today = last_sent >= eight_am_today

      # If it's before 2 PM, only check 8 AM
      if current_time.hour < 14
        return !sent_at_8am_today
      end

      # If it's 2 PM or later, check both 8 AM and 2 PM
      two_pm_today = today_start + 14.hours
      sent_at_2pm_today = last_sent >= two_pm_today

      # Send if we haven't sent at 2 PM today (regardless of 8 AM status)
      return !sent_at_2pm_today
    end

    # Before 8 AM - don't send yet
    false
  end

  def should_send_weekly_digest?(last_sent_at)
    return true if last_sent_at.nil?

    # Send weekly digest if it's been more than 7 days since last sent
    # and it's Monday morning (between 8 AM and 10 AM)
    current_time = Time.current
    last_sent = last_sent_at.is_a?(String) ? Time.parse(last_sent_at) : last_sent_at

    days_since_last = (current_time - last_sent) / 1.day
    is_monday_morning = current_time.wday == 1 && current_time.hour >= 8 && current_time.hour <= 10

    days_since_last >= 7 && is_monday_morning
  end
end
