class PastDueTaskNotificationJob < ActiveJob::Base
  queue_as :notifications

  # Don't retry if tasks are already completed - they've already succeeded
  discard_on(ActiveRecord::RecordNotFound) do |job, error|
    Rails.logger.info "Discarding job - task or transaction no longer exists: #{error.message}"
  end

  def perform
    Rails.logger.info "Starting TaskNotificationJob"

    if Rails.env.development? && !should_run_in_development?
      Rails.logger.info "Skipping TaskNotificationJob in development - not scheduled time (current hour: #{Time.current.hour})"
      return
    end

    process_past_due_tasks
    process_upcoming_task_reminders

    Rails.logger.info "Completed TaskNotificationJob"
  rescue => e
    Rails.logger.error "Error in TaskNotificationJob: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")

    # Don't retry if it's a data issue (task already completed, transaction deleted, etc.)
    if e.message.include?("already completed") || e.message.include?("not found") || e.message.include?("deleted")
      Rails.logger.info "Discarding job - task already processed or no longer exists"
      return
    end

    raise e
  end

  def should_run_in_development?
    current_hour = Time.current.hour
    # Only run at scheduled time (8 AM) in development
    # Allow override with environment variable
    return true if ENV["ALLOW_NOTIFICATION_JOB_ANYTIME"] == "true"
    current_hour == 8
  end

  private

  def process_past_due_tasks
    # Find all past due tasks that haven't been completed
    # Exclude tasks from deleted or inactive transactions
    past_due_tasks = TransactionTask.joins(:parent_transaction)
                                   .includes(parent_transaction: :user)
                                   .where(status: :PAST_DUE, completed: false)
                                   .where("due_date < ?", Date.current)
                                   .where(transactions: { deleted: false, is_active: true })

    Rails.logger.info "Found #{past_due_tasks.count} past due tasks"
    puts "Found #{past_due_tasks.count} past due tasks"

    # Group tasks by user, then by transaction
    # Each user will receive separate emails for each transaction with past due tasks
    tasks_by_user_and_transaction = {}

    past_due_tasks.find_each do |task|
      # Skip if task was already completed since the query ran
      next if task.completed?

      # Double-check transaction is still active and not deleted
      next if task.parent_transaction.deleted? || !task.parent_transaction.is_active?

      user = task.parent_transaction.user
      next unless user.present?
      next unless user.onboarding_completed?

      transaction = task.parent_transaction
      tasks_by_user_and_transaction[user] ||= {}
      tasks_by_user_and_transaction[user][transaction] ||= []
      tasks_by_user_and_transaction[user][transaction] << task
    end

    # Process each user's transactions separately
    puts "\nProcessing notifications for #{tasks_by_user_and_transaction.count} user(s)..."
    processed_count = 0

    tasks_by_user_and_transaction.each do |user, transactions_hash|
      puts "\nUser: #{user.name || user.email} (ID: #{user.id})"
      puts "  Transactions with past due tasks: #{transactions_hash.count}"

      transactions_hash.each do |transaction, tasks|
        # Filter out any tasks that were completed or transactions deleted since grouping
        valid_tasks = tasks.select do |task|
          task.reload
          !task.completed? &&
          !task.parent_transaction.deleted? &&
          task.parent_transaction.is_active?
        end

        if valid_tasks.empty?
          puts "  ⚠️ Transaction #{transaction.id} (#{transaction.address}) - all tasks were completed or transaction deleted"
          next
        end

        puts "  Transaction: #{transaction.address} (#{transaction.id}) - #{valid_tasks.count} task(s)"
        process_past_due_tasks_for_transaction(user, transaction, valid_tasks)
        processed_count += 1
      end
    end

    puts "\n✅ Processed notifications for #{processed_count} transaction(s)"
  end

  def process_upcoming_task_reminders
    # Find tasks due in 5 days
    # Exclude tasks from deleted or inactive transactions
    five_day_reminders = TransactionTask.joins(:parent_transaction)
                                       .includes(parent_transaction: :user)
                                       .where(completed: false)
                                       .where("due_date = ?", 5.days.from_now.to_date)
                                       .where(transactions: { deleted: false, is_active: true })

    Rails.logger.info "Found #{five_day_reminders.count} tasks due in 5 days"

    five_day_reminders.find_each do |task|
      # Skip if task was already completed since the query ran
      next if task.completed?

      # Double-check transaction is still active and not deleted
      next if task.parent_transaction.deleted? || !task.parent_transaction.is_active?

      process_upcoming_task_reminder(task, 5)
    end

    # Find tasks due in 1 day
    # Exclude tasks from deleted or inactive transactions
    one_day_reminders = TransactionTask.joins(:parent_transaction)
                                      .includes(parent_transaction: :user)
                                      .where(completed: false)
                                      .where("due_date = ?", 1.day.from_now.to_date)
                                      .where(transactions: { deleted: false, is_active: true })

    Rails.logger.info "Found #{one_day_reminders.count} tasks due in 1 day"

    one_day_reminders.find_each do |task|
      # Skip if task was already completed since the query ran
      next if task.completed?

      # Double-check transaction is still active and not deleted
      next if task.parent_transaction.deleted? || !task.parent_transaction.is_active?

      process_upcoming_task_reminder(task, 1)
    end
  end

  private

  def process_past_due_tasks_for_transaction(user, transaction, tasks)
    return if tasks.empty?

    preference_service = UserNotificationPreferenceService.new(user)
    notification_type = "task_deadline_reminders"

    frequency = preference_service.frequency_for(notification_type)
    last_sent_at = preference_service.last_notification_sent_at(notification_type)
    should_send = preference_service.should_send_notification?(notification_type)

    Rails.logger.info "Checking notification preferences for user #{user.id} (transaction #{transaction.id}):"
    Rails.logger.info "  - Notification type: #{notification_type}"
    Rails.logger.info "  - Frequency setting: #{frequency}"
    Rails.logger.info "  - Last sent at: #{last_sent_at || 'never'}"
    Rails.logger.info "  - Should send: #{should_send}"
    Rails.logger.info "  - Current time: #{Time.current} (#{Time.current.hour}:00)"

    unless should_send
      Rails.logger.warn "⚠️ Skipping past due tasks for transaction #{transaction.id} (user #{user.id}) - notification frequency/timing not met (frequency: #{frequency}, last sent: #{last_sent_at || 'never'})"
      puts "⚠️ Skipping notifications for user #{user.id} - frequency check failed (frequency: #{frequency}, current hour: #{Time.current.hour}, last sent: #{last_sent_at || 'never'})"
      return
    end

    enabled_methods = preference_service.enabled_methods_for(notification_type)
    Rails.logger.info "  - Enabled methods: #{enabled_methods.inspect}"

    if enabled_methods.empty?
      Rails.logger.warn "⚠️ Skipping past due tasks for transaction #{transaction.id} (user #{user.id}) - no notification methods enabled"
      puts "⚠️ Skipping notifications for user #{user.id} - no notification methods enabled"
      return
    end

    Rails.logger.info "✅ Processing #{tasks.count} past due task(s) for transaction #{transaction.id} (user #{user.id}) - enabled methods: #{enabled_methods.join(', ')}"
    puts "✅ Processing #{tasks.count} past due task(s) for transaction #{transaction.id} (user #{user.id})"
    puts "  Enabled methods: #{enabled_methods.inspect}"

    notification_sent = false

    if enabled_methods.include?("Email") && user.email.present?
      Rails.logger.info "📧 Email is enabled - sending email to #{user.email}"
      puts "  📧 Sending email to #{user.email}"
      send_past_due_tasks_email(user, transaction, tasks, user.email)
      notification_sent = true
    elsif enabled_methods.include?("Email")
      Rails.logger.warn "⚠️ Email is enabled but user #{user.id} has no email address"
      puts "  ⚠️ Email enabled but no email address for user"
    end

    if enabled_methods.include?("SMS")
      Rails.logger.info "📱 SMS is enabled for user #{user.id}, attempting to send summarized SMS for transaction #{transaction.id} with #{tasks.count} task(s)"
      puts "  📱 SMS is enabled - attempting to send SMS"
      send_past_due_tasks_sms(user, transaction, tasks)
      notification_sent = true
    else
      Rails.logger.warn "⚠️ SMS not in enabled methods for user #{user.id} - enabled methods: #{enabled_methods.inspect}. SMS will not be sent."
      puts "  ⚠️ SMS not enabled - enabled methods: #{enabled_methods.inspect}"
    end

    if enabled_methods.include?("In-App")
      tasks.each do |task|
        create_in_app_notification(task, user)
      end
      notification_sent = true
    end

    if notification_sent
      preference_service.update_last_notification_sent_at(notification_type)
      Rails.logger.info "✅ Updated last_notification_sent_at for user #{user.id}, notification_type #{notification_type}"
    end

  rescue => e
    Rails.logger.error "Error processing past due tasks for transaction #{transaction.id}: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")
  end

  def send_past_due_tasks_email(user, transaction, tasks, email)
    PastDueTaskMailer.notification(
      tasks: tasks,
      transaction: transaction,
      user: user,
      email: email
    ).deliver_now

    Rails.logger.info "Sent past due tasks summary email to #{email} for transaction #{transaction.id} with #{tasks.count} task(s)"
  rescue => e
    Rails.logger.error "Failed to send past due tasks email to #{email} for transaction #{transaction.id}: #{e.message}"
  end

  def process_upcoming_task_reminder(task, days_until_due)
    # Re-check if task is still not completed (may have changed since query)
    task.reload
    return if task.completed?
    return if task.parent_transaction.deleted? || !task.parent_transaction.is_active?

    user = task.parent_transaction.user
    return unless user.present?

    return unless user.onboarding_completed?

    preference_service = UserNotificationPreferenceService.new(user)
    notification_type = "task_deadline_reminders"

    unless preference_service.should_send_notification?(notification_type)
      Rails.logger.info "Skipping upcoming task reminder #{task.id} for user #{user.id} - notification frequency/timing not met"
      return
    end

    enabled_methods = preference_service.enabled_methods_for(notification_type)

    if enabled_methods.empty?
      Rails.logger.info "Skipping upcoming task reminder #{task.id} for user #{user.id} - no notification methods enabled"
      return
    end

    Rails.logger.info "Processing upcoming task reminder #{task.id} for user #{user.id} (due in #{days_until_due} days)"

    if enabled_methods.include?("Email") && user.email.present?
      send_upcoming_task_email(task, user, user.email, days_until_due)
    end

    if enabled_methods.include?("SMS")
      send_upcoming_task_sms(task, user, days_until_due)
    end

    if enabled_methods.include?("In-App")
      create_in_app_notification(task, user, "upcoming")
    end

  rescue => e
    Rails.logger.error "Error processing upcoming task reminder #{task.id}: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")
  end

  def send_upcoming_task_email(task, user, email, days_until_due)
    TaskReminderMailer.notification(
      task: task,
      user: user,
      email: email,
      days_until_due: days_until_due
    ).deliver_now

    Rails.logger.info "Sent upcoming task email to #{email} for task #{task.id} (due in #{days_until_due} days)"
  rescue => e
    Rails.logger.error "Failed to send upcoming task email to #{email}: #{e.message}"
  end

  def send_past_due_tasks_sms(user, transaction, tasks)
    if Rails.env.development?
      Rails.logger.info "Skipping SMS notification in development mode for past due tasks"
      puts "  ⚠️ Skipping SMS - development mode"
      return
    end

    Rails.logger.info "📱 Starting SMS send process for transaction #{transaction.id} with #{tasks.count} past due task(s) for user #{user.id}"
    puts "  📱 Starting SMS send process..."

    phone_number = get_user_phone_number(user)
    Rails.logger.info "📱 Phone number lookup for user #{user.id}: #{phone_number.present? ? "FOUND: #{phone_number.inspect}" : 'NOT FOUND'}"
    puts "  📱 Phone number: #{phone_number.present? ? "FOUND (#{phone_number})" : 'NOT FOUND'}"

    unless phone_number.present?
      Rails.logger.error "❌ Skipping SMS for past due tasks - user #{user.id} has no phone number in user_phone_numbers (count: #{user.user_phone_numbers.count})"
      puts "  ❌ Skipping SMS - no phone number found (user has #{user.user_phone_numbers.count} phone number(s))"
      return
    end

    address = transaction.address || "Unknown Property"
    current_hour = Time.current.hour
    is_morning = current_hour == 8

    if is_morning
      user_first_name = user.name&.split&.first || user.nickname || user.email.split("@").first
      tasks_due_today = TransactionTask.joins(:parent_transaction)
                                       .where(transaction_id: transaction.id)
                                       .where(completed: false)
                                       .where("due_date = ?", Date.current)
                                       .where(transactions: { deleted: false, is_active: true })
                                       .count
      past_due_count = tasks.count

      task_info = []
      task_info << "#{tasks_due_today} task#{tasks_due_today > 1 ? 's' : ''} that #{tasks_due_today > 1 ? 'are' : 'is'} due today" if tasks_due_today > 0
      task_info << "#{past_due_count} task#{past_due_count > 1 ? 's' : ''} that #{past_due_count > 1 ? 'are' : 'is'} past due" if past_due_count > 0

      if task_info.empty?
        message = build_standard_message(tasks, address)
      else
        message = "Hi #{user_first_name}, Subi here. To keep you updated on #{address}: we have #{task_info.join(', and ')}. Check your dashboard when you're ready to get started."
      end
    else
      message = build_standard_message(tasks, address)
    end

    begin
      Rails.logger.info "📱 Attempting to initialize TwilioSmsService and send summarized SMS. Phone number: #{phone_number.inspect}"
      twilio_service = TwilioSmsService.new
      Rails.logger.info "📱 TwilioSmsService initialized successfully, calling send_sms"
      result = twilio_service.send_sms(phone_number, message)

      if result[:success]
        Rails.logger.info "✅ Sent past due tasks summary SMS successfully for transaction #{transaction.id} with #{tasks.count} task(s) (SID: #{result[:message_sid]})"
        puts "  ✅ SMS sent successfully (SID: #{result[:message_sid]})"
      else
        Rails.logger.error "❌ Failed to send past due tasks SMS: #{result[:error]} (Error Code: #{result[:error_code]})"
        puts "  ❌ SMS failed: #{result[:error]} (Error Code: #{result[:error_code]})"
      end
    rescue => e
      Rails.logger.error "❌ Exception sending past due tasks SMS: #{e.class.name} - #{e.message}"
      Rails.logger.error e.backtrace.join("\n")
      puts "  ❌ Exception sending SMS: #{e.class.name} - #{e.message}"
    end
  end

  def build_standard_message(tasks, address)
    if tasks.count == 1
      task = tasks.first
      days_overdue = (Date.current - task.due_date.to_date).to_i
      "⚠️ Subi Alert: Past due task '#{task.name}' (#{days_overdue} day#{days_overdue > 1 ? 's' : ''} overdue) for #{address}. Check your dashboard."
    else
      task_count = tasks.count
      total_days_overdue = tasks.sum { |t| (Date.current - t.due_date.to_date).to_i }
      avg_days_overdue = (total_days_overdue.to_f / task_count).round

      task_names = tasks.map(&:name).join(", ")
      if task_names.length > 50
        task_names = tasks.first(2).map(&:name).join(", ") + " and #{task_count - 2} more"
      end

      "⚠️ Subi Alert: #{task_count} past due task#{task_count > 1 ? 's' : ''} (avg #{avg_days_overdue} day#{avg_days_overdue > 1 ? 's' : ''} overdue) for #{address}: #{task_names}. Check your dashboard."
    end
  end

  def send_upcoming_task_sms(task, user, days_until_due)
    if Rails.env.development?
      Rails.logger.info "Skipping SMS notification in development mode for upcoming task reminder #{task.id}"
      return
    end

    phone_number = get_user_phone_number(user)

    unless phone_number.present?
      Rails.logger.warn "Skipping SMS for upcoming task reminder #{task.id} - user #{user.id} has no phone number"
      return
    end

    transaction = task.parent_transaction
    address = transaction.address || "Unknown Property"

    message = "📅 Subi Reminder: Task '#{task.name}' is due in #{days_until_due} day#{days_until_due > 1 ? 's' : ''} for #{address}. " \
              "Check your dashboard to stay on track."

    begin
      twilio_service = TwilioSmsService.new
      result = twilio_service.send_sms(phone_number, message)

      if result[:success]
        Rails.logger.info "Sent upcoming task SMS to #{phone_number} for task #{task.id} (due in #{days_until_due} days)"
      else
        Rails.logger.error "Failed to send upcoming task SMS to #{phone_number}: #{result[:error]}"
      end
    rescue => e
      Rails.logger.error "Error sending upcoming task SMS for task #{task.id}: #{e.message}"
      Rails.logger.error e.backtrace.join("\n")
    end
  end

  def create_in_app_notification(task, user, type = "past_due")
    notification_type = type == "upcoming" ? "upcoming task reminder" : "past due task"
    Rails.logger.info "Created in-app notification for #{notification_type} #{task.id} for user #{user.id}"
  rescue => e
    Rails.logger.error "Failed to create in-app notification for task #{task.id}: #{e.message}"
  end

  # Get user's phone number from user_phone_numbers association
  def get_user_phone_number(user)
    phone_from_association = user.user_phone_numbers.first&.phone_number
    if phone_from_association.present?
      Rails.logger.info "📱 Found phone number from user_phone_numbers: #{phone_from_association.inspect} (user #{user.id} has #{user.user_phone_numbers.count} phone number(s))"
      return phone_from_association
    end

    Rails.logger.warn "📱 No phone number found for user #{user.id} - user_phone_numbers.count=#{user.user_phone_numbers.count}"
    nil
  end
end
