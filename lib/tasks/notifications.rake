namespace :notifications do
  desc "Process all notification triggers"
  task process_all: :environment do
    puts "Processing all notification triggers..."
    NotificationTriggerService.process_all_triggers
    puts "Notification triggers processing started"
  end

  desc "Process notification triggers for a specific type"
  task :process_type, [ :trigger_type ] => :environment do |task, args|
    trigger_type = args[:trigger_type]
    if trigger_type.blank?
      puts "Usage: rake notifications:process_type[trigger_type]"
      puts "Available trigger types: transaction_due_date, task_completion, document_upload, team_activity"
      exit 1
    end

    puts "Processing notification triggers for type: #{trigger_type}"
    NotificationTriggerService.process_trigger_type(trigger_type)
    puts "Notification triggers processing started for type: #{trigger_type}"
  end

  desc "Process notification triggers for a specific team"
  task :process_team, [ :team_id ] => :environment do |task, args|
    team_id = args[:team_id]
    if team_id.blank?
      puts "Usage: rake notifications:process_team[team_id]"
      exit 1
    end

    team = Team.find_by(id: team_id)
    unless team
      puts "Team with ID #{team_id} not found"
      exit 1
    end

    puts "Processing notification triggers for team: #{team.name} (#{team_id})"
    NotificationTriggerService.process_team_triggers(team_id)
    puts "Notification triggers processing started for team: #{team.name}"
  end

  desc "Show notification trigger statistics"
  task :stats, [ :team_id ] => :environment do |task, args|
    team_id = args[:team_id]
    stats = NotificationTriggerService.get_trigger_stats(team_id)

    puts "Notification Trigger Statistics"
    puts "=" * 40

    if team_id.present?
      team = Team.find_by(id: team_id)
      puts "Team: #{team&.name} (#{team_id})"
    else
      puts "All Teams"
    end

    puts "Total triggers: #{stats[:total]}"
    puts "Active triggers: #{stats[:active]}"
    puts "Inactive triggers: #{stats[:inactive]}"

    puts "\nBy trigger type:"
    stats[:by_type].each do |type, count|
      puts "  #{type}: #{count}"
    end

    puts "\nBy priority:"
    stats[:by_priority].each do |priority, count|
      puts "  Priority #{priority}: #{count}"
    end
  end

  desc "Create a sample notification trigger"
  task :create_sample, [ :team_id, :trigger_type ] => :environment do |task, args|
    team_id = args[:team_id]
    trigger_type = args[:trigger_type] || "transaction_due_date"

    if team_id.blank?
      puts "Usage: rake notifications:create_sample[team_id,trigger_type]"
      puts "Available trigger types: transaction_due_date, task_completion, document_upload, team_activity"
      exit 1
    end

    team = Team.find_by(id: team_id)
    unless team
      puts "Team with ID #{team_id} not found"
      exit 1
    end

    # Find or create a notification type
    notification_type = team.team_notification_types.first
    unless notification_type
      puts "No notification types found for team. Please create one first."
      exit 1
    end

    # Set default conditions based on trigger type
    conditions = case trigger_type
    when "transaction_due_date"
      { "days_ahead" => 7 }
    when "task_completion", "document_upload", "team_activity"
      { "hours_since" => 24 }
    else
      {}
    end

    trigger = NotificationTriggerService.create_trigger(
      team: team,
      notification_type: notification_type,
      trigger_type: trigger_type,
      conditions: conditions,
      description: "Sample #{trigger_type} trigger",
      priority: 1
    )

    if trigger
      puts "Created sample notification trigger:"
      puts "  ID: #{trigger.id}"
      puts "  Type: #{trigger.trigger_type}"
      puts "  Team: #{team.name}"
      puts "  Conditions: #{trigger.trigger_condition}"
    else
      puts "Failed to create sample notification trigger"
    end
  end

  desc "Test email delivery for a specific trigger"
  task :test_email, [ :trigger_id ] => :environment do |task, args|
    trigger_id = args[:trigger_id]
    if trigger_id.blank?
      puts "Usage: rake notifications:test_email[trigger_id]"
      exit 1
    end

    trigger = NotificationTrigger.find_by(id: trigger_id)
    unless trigger
      puts "Notification trigger with ID #{trigger_id} not found"
      exit 1
    end

    puts "Testing email delivery for trigger: #{trigger.trigger_type}"
    puts "Team: #{trigger.team.name}"
    puts "Conditions: #{trigger.trigger_condition}"

    # Get the first user with email enabled for this trigger
    user = trigger.team.team_users.joins(:user)
      .joins("LEFT JOIN user_notification_preferences ON user_notification_preferences.user_id = users.id")
      .where("user_notification_preferences.team_id = ? AND user_notification_preferences.team_notification_type_id = ? AND user_notification_preferences.email_enabled = ?",
             trigger.team_id, trigger.team_notification_type_id, true)
      .or(trigger.team.team_users.joins(:user).where("user_notification_preferences.id IS NULL"))
      .first&.user

    unless user
      puts "No users found with email notifications enabled for this trigger"
      exit 1
    end

    puts "Sending test email to: #{user.email}"

    # Create notification data
    notification_data = {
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

    # Send test email
    begin
      NotificationMailer.trigger_notification(
        email: user.email,
        user: user,
        trigger: trigger,
        notification_data: notification_data
      ).deliver_now

      puts "Test email sent successfully!"
    rescue => e
      puts "Failed to send test email: #{e.message}"
    end
  end
end
