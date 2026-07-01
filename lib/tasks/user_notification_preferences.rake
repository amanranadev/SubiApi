namespace :user_notification_preferences do
  desc "Initialize default notification preferences for all users who don't have them"
  task initialize_defaults: :environment do
    puts "Initializing default notification preferences for users..."

    users_without_preferences = User.left_joins(:user_notification_preference_v2s)
                                   .where(user_notification_preference_v2s: { id: nil })

    puts "Found #{users_without_preferences.count} users without notification preferences"

    users_without_preferences.find_each do |user|
      begin
        preferences = UserNotificationPreferenceV2.default_preferences_for_user(user)
        puts "✅ Created #{preferences.count} default preferences for user #{user.email}"
      rescue => e
        puts "❌ Failed to create preferences for user #{user.email}: #{e.message}"
      end
    end

    puts "Completed initializing default notification preferences"
  end

  desc "Show notification preferences for a specific user"
  task :show, [ :user_email ] => :environment do |t, args|
    if args[:user_email].blank?
      puts "Usage: rails user_notification_preferences:show[user@example.com]"
      exit 1
    end

    user = User.find_by(email: args[:user_email])
    unless user
      puts "User with email #{args[:user_email]} not found"
      exit 1
    end

    puts "Notification preferences for #{user.email}:"
    puts "=" * 50

    preferences = user.user_notification_preference_v2s.order(:notification_type)

    if preferences.empty?
      puts "No notification preferences found. Run 'rails user_notification_preferences:initialize_defaults' to create them."
    else
      preferences.each do |pref|
        puts "\n#{pref.title}:"
        puts "  Type: #{pref.notification_type}"
        puts "  Email: #{pref.email_enabled? ? '✅' : '❌'}"
        puts "  SMS: #{pref.sms_enabled? ? '✅' : '❌'}"
        puts "  In-App: #{pref.in_app_enabled? ? '✅' : '❌'}"
        puts "  Push: #{pref.push_enabled? ? '✅' : '❌'}"
        puts "  Frequency: #{pref.frequency_display}"
        puts "  Enabled Methods: #{pref.enabled_methods.join(', ')}"
      end
    end
  end

  desc "Test notification preference service for a user"
  task :test, [ :user_email ] => :environment do |t, args|
    if args[:user_email].blank?
      puts "Usage: rails user_notification_preferences:test[user@example.com]"
      exit 1
    end

    user = User.find_by(email: args[:user_email])
    unless user
      puts "User with email #{args[:user_email]} not found"
      exit 1
    end

    puts "Testing notification preferences for #{user.email}:"
    puts "=" * 50

    service = UserNotificationPreferenceService.new(user)

    notification_types = %w[transaction_status_updates task_deadline_reminders performance_insights account_notifications]

    notification_types.each do |type|
      puts "\n#{type.humanize}:"
      puts "  Email enabled: #{service.email_enabled_for?(type) ? '✅' : '❌'}"
      puts "  SMS enabled: #{service.sms_enabled_for?(type) ? '✅' : '❌'}"
      puts "  In-App enabled: #{service.in_app_enabled_for?(type) ? '✅' : '❌'}"
      puts "  Push enabled: #{service.push_enabled_for?(type) ? '✅' : '❌'}"
      puts "  Frequency: #{service.frequency_for(type)}"
      puts "  Should send now: #{service.should_send_notification?(type) ? '✅' : '❌'}"
      puts "  Enabled methods: #{service.enabled_methods_for(type).join(', ')}"
    end
  end

  desc "Reset all notification preferences to defaults"
  task reset_to_defaults: :environment do
    puts "Resetting all notification preferences to defaults..."

    User.find_each do |user|
      begin
        # Delete existing preferences
        user.user_notification_preference_v2s.destroy_all

        # Create new default preferences
        preferences = UserNotificationPreferenceV2.default_preferences_for_user(user)
        puts "✅ Reset preferences for user #{user.email} (#{preferences.count} preferences created)"
      rescue => e
        puts "❌ Failed to reset preferences for user #{user.email}: #{e.message}"
      end
    end

    puts "Completed resetting notification preferences"
  end
end
