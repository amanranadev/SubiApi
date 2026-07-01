class NotificationTriggerJob < ActiveJob::Base
  queue_as :notifications

  # Don't retry if trigger or related data no longer exists
  discard_on(ActiveRecord::RecordNotFound, NameError) do |job, error|
    Rails.logger.info "Discarding job - trigger or related data no longer exists: #{error.message}"
  end

  def perform(trigger_type = nil, team_id = nil)
    Rails.logger.info "Starting NotificationTriggerJob for trigger_type: #{trigger_type}, team_id: #{team_id}"

    triggers = get_active_triggers(trigger_type, team_id)

    Rails.logger.info "Found #{triggers.count} active triggers to process"

    triggers.find_each do |trigger|
      # Re-check if trigger is still active (may have been deactivated)
      trigger.reload
      next unless trigger.is_active?

      process_trigger(trigger)
    end

    Rails.logger.info "Completed NotificationTriggerJob"
  rescue NameError => e
    # If NotificationTrigger model doesn't exist, don't retry
    Rails.logger.error "NotificationTrigger model not found: #{e.message}"
    Rails.logger.error "This job will not be retried"
    # Don't raise - discard the job
  rescue => e
    Rails.logger.error "Error in NotificationTriggerJob: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")

    # Don't retry if it's a data issue (trigger deleted, team deleted, etc.)
    if e.message.include?("not found") || e.message.include?("deleted") || e.is_a?(ActiveRecord::RecordNotFound)
      Rails.logger.info "Discarding job - trigger or related data no longer exists"
      return
    end

    raise e
  end

  private

  def get_active_triggers(trigger_type, team_id)
    # Use global namespace to avoid constant lookup issues
    scope = ::NotificationTrigger.where(is_active: true)

    scope = scope.where(trigger_type: trigger_type) if trigger_type.present?
    scope = scope.where(team_id: team_id) if team_id.present?

    scope.order(:priority, :created_at)
  rescue NameError => e
    # If NotificationTrigger model doesn't exist, return empty scope
    Rails.logger.error "NotificationTrigger model not found: #{e.message}"
    Rails.logger.error "Returning empty scope - this job will complete without processing triggers"
    EmptyScope.new
  end

  # Empty scope class to handle missing model gracefully
  class EmptyScope
    def find_each(&block)
      # No-op - nothing to iterate
    end

    def count
      0
    end
  end

  def process_trigger(trigger)
    Rails.logger.info "Processing trigger #{trigger.id} (#{trigger.trigger_type}) for team #{trigger.team_id}"

    users = get_users_for_trigger(trigger)

    Rails.logger.info "Found #{users.count} users to notify for trigger #{trigger.id}"

    users.each do |user|
      process_user_notification(trigger, user)
    end
  rescue => e
    Rails.logger.error "Error processing trigger #{trigger.id}: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")
  end

  def get_users_for_trigger(trigger)
    team_users = trigger.team.team_users.includes(:user)

    # Get all users from the team
    users = team_users.map(&:user).uniq

    # Filter users based on trigger conditions
    # Note: Notification preferences (frequency, methods) are checked per user in process_user_notification
    users.select do |user|
      meets_trigger_conditions?(trigger, user)
    end
  end

  def meets_trigger_conditions?(trigger, user)
    conditions = trigger.trigger_condition || {}
    return false unless user.onboarding_completed?

    case trigger.trigger_type
    when "transaction_due_date"
      check_transaction_due_date_conditions(conditions, user)
    when "task_completion"
      check_task_completion_conditions(conditions, user)
    when "document_upload"
      check_document_upload_conditions(conditions, user)
    when "team_activity"
      check_team_activity_conditions(conditions, user)
    else
      true
    end
  end

  def check_transaction_due_date_conditions(conditions, user)
    days_ahead = conditions["days_ahead"] || 7
    due_date = Date.current + days_ahead.days

    user.transactions
      .where("due_date <= ? AND due_date >= ?", due_date, Date.current)
      .where(completed: false)
      .exists?
  end

  def check_task_completion_conditions(conditions, user)
    hours_since = conditions["hours_since"] || 24
    since_time = hours_since.hours.ago

    user.transactions.joins(:transaction_tasks)
      .where("transaction_tasks.completed_at >= ?", since_time)
      .exists?
  end

  def check_document_upload_conditions(conditions, user)
    hours_since = conditions["hours_since"] || 24
    since_time = hours_since.hours.ago

    user.user_uploads
      .where("created_at >= ?", since_time)
      .exists?
  end

  def check_team_activity_conditions(conditions, user)
    hours_since = conditions["hours_since"] || 24
    since_time = hours_since.hours.ago

    user.teams.joins(:team_users)
      .where("team_users.created_at >= ?", since_time)
      .exists?
  end

  def process_user_notification(trigger, user)
    Rails.logger.info "Processing notification for user #{user.id} on trigger #{trigger.id}"

    return unless user.onboarding_completed?

    notification_type = UserNotificationPreferenceService.map_trigger_type_to_notification_type(trigger.trigger_type)
    preference_service = UserNotificationPreferenceService.new(user)

    # Check frequency/timing preferences
    unless preference_service.should_send_notification?(notification_type)
      Rails.logger.info "Skipping notification for user #{user.id} on trigger #{trigger.id} - notification frequency/timing not met"
      return
    end

    # Get enabled delivery methods
    enabled_methods = preference_service.enabled_methods_for(notification_type)

    if enabled_methods.empty?
      Rails.logger.info "Skipping notification for user #{user.id} on trigger #{trigger.id} - no notification methods enabled"
      return
    end

    Rails.logger.info "Processing notification for user #{user.id} on trigger #{trigger.id} - enabled methods: #{enabled_methods.join(', ')}"

    notification_data = build_notification_data(trigger, user)

    # Send notifications via enabled methods
    if enabled_methods.include?("Email") && user.email.present?
      send_email_notification(trigger, user, user.email, notification_data)
    end

    if enabled_methods.include?("SMS")
      send_sms_notification(trigger, user, notification_data)
    end

    if enabled_methods.include?("In-App")
      create_in_app_notification(trigger, user, notification_data)
    end

  rescue => e
    Rails.logger.error "Error processing notification for user #{user.id}: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")
  end

  def build_notification_data(trigger, user)
    {
      trigger_type: trigger.trigger_type,
      trigger_id: trigger.id,
      team_id: trigger.team_id,
      team_name: trigger.team.name,
      notification_type: trigger.team_notification_type.name,
      conditions: trigger.trigger_condition,
      user_id: user.id,
      user_name: user.name || user.email,
      timestamp: Time.current
    }
  end

  def send_email_notification(trigger, user, email, notification_data)
    NotificationMailer.trigger_notification(
      email: email,
      user: user,
      trigger: trigger,
      notification_data: notification_data
    ).deliver_now

    Rails.logger.info "Sent email notification to #{email} for trigger #{trigger.id}"
  rescue => e
    Rails.logger.error "Failed to send email notification to #{email}: #{e.message}"
  end

  def send_sms_notification(trigger, user, notification_data)
    if Rails.env.development?
      Rails.logger.info "Skipping SMS notification in development mode for trigger #{trigger.id}"
      return
    end

    phone_number = get_user_phone_number(user)

    unless phone_number.present?
      Rails.logger.warn "Skipping SMS for trigger #{trigger.id} - user #{user.id} has no phone number in user_phone_numbers (count: #{user.user_phone_numbers.count})"
      return
    end

    message = build_sms_message(trigger, notification_data)

    begin
      twilio_service = TwilioSmsService.new
      result = twilio_service.send_sms(phone_number, message)

      if result[:success]
        Rails.logger.info "✅ Sent SMS notification to #{phone_number} for trigger #{trigger.id} (SID: #{result[:message_sid]})"
      else
        Rails.logger.error "❌ Failed to send SMS notification to #{phone_number} for trigger #{trigger.id}: #{result[:error]} (Error Code: #{result[:error_code]})"
      end
    rescue => e
      Rails.logger.error "❌ Exception sending SMS notification for trigger #{trigger.id}: #{e.class.name} - #{e.message}"
      Rails.logger.error e.backtrace.join("\n")
    end
  end

  def build_sms_message(trigger, notification_data)
    case trigger.trigger_type
    when "transaction_due_date"
      days_ahead = notification_data[:conditions]["days_ahead"] || 7
      "🏠 Subi Alert: You have transactions due in #{days_ahead} days. Check your dashboard for details."
    when "task_completion"
      hours_since = notification_data[:conditions]["hours_since"] || 24
      "✅ Subi Update: Tasks have been completed in the last #{hours_since} hours. Check your dashboard for details."
    when "document_upload"
      hours_since = notification_data[:conditions]["hours_since"] || 24
      "📄 Subi Alert: New documents have been uploaded in the last #{hours_since} hours. Check your dashboard to review."
    when "team_activity"
      hours_since = notification_data[:conditions]["hours_since"] || 24
      "👥 Subi Update: There has been team activity in the last #{hours_since} hours. Check your dashboard for details."
    else
      "📢 Subi Notification: You have a new notification. Check your dashboard for details."
    end
  end

  def get_user_phone_number(user)
    phone_from_association = user.user_phone_numbers.first&.phone_number
    if phone_from_association.present?
      Rails.logger.info "📱 Found phone number from user_phone_numbers: #{phone_from_association.inspect} (user #{user.id} has #{user.user_phone_numbers.count} phone number(s))"
      return phone_from_association
    end

    Rails.logger.warn "📱 No phone number found for user #{user.id} - user_phone_numbers.count=#{user.user_phone_numbers.count}"
    nil
  end

  def create_in_app_notification(trigger, user, notification_data)
    notification_class = get_notification_class(trigger.trigger_type)

    if notification_class
      notification_class.with(
        record: trigger,
        recipient: user,
        notification_data: notification_data
      ).deliver_later

      Rails.logger.info "Created in-app notification for user #{user.id}"
    end
  rescue => e
    Rails.logger.error "Failed to create in-app notification for user #{user.id}: #{e.message}"
  end

  def get_notification_class(trigger_type)
    case trigger_type
    when "transaction_due_date"
      TransactionDueDateNotification
    when "task_completion"
      TaskCompletionNotification
    when "document_upload"
      DocumentUploadNotification
    when "team_activity"
      TeamActivityNotification
    else
      nil
    end
  end
end
