namespace :test do
  desc "Test PSA processing notifications (started and completed)"
  task psa_notifications: :environment do
    # Use inline adapter for immediate processing
    original_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :inline

    puts "=" * 80
    puts "Testing PSA Processing Notifications"
    puts "=" * 80

    # Find or create test user
    email = "david@withmarian.com"
    user = User.find_by(email: email) || User.create!(
      email: email,
      name: "David",
      password: "password123",
      password_confirmation: "password123"
    )
    puts "\n✓ Using user: #{user.email} (ID: #{user.id})"

    # Ensure user has phone number
    unless user.user_phone_numbers.exists?
      user.user_phone_numbers.create!(phone_number: "+18475589934")
      puts "✓ Added phone number: +18475589934"
    else
      puts "✓ Phone number already exists: #{user.user_phone_numbers.first.phone_number}"
    end

    # Ensure user has email notifications enabled
    preference = UserNotificationPreferenceV2.find_or_create_by!(
      user: user,
      notification_type: "transaction_status_updates"
    ) do |pref|
      pref.email_enabled = true
      pref.sms_enabled = false
      pref.in_app_enabled = true
      pref.frequency = "realTime"
    end
    preference.update!(
      email_enabled: true,
      sms_enabled: true,
      frequency: "realTime"
    )
    puts "✓ Email and SMS notifications enabled for transaction_status_updates"

    # Create a test user_upload
    user_upload = user.user_uploads.create!(
      extraction_status: :extracted,
      extracted_text: "Test document text for notification testing",
      extraction_cached_at: Time.current
    )
    puts "✓ Created test user_upload (ID: #{user_upload.id})"

    # Clear previous deliveries
    ActionMailer::Base.deliveries.clear
    puts "\n✓ Cleared previous email deliveries"

    puts "\n" + "=" * 80
    puts "Testing PsaProcessingStartedNotification"
    puts "=" * 80

    # Test processing started notification
    notification_started = PsaProcessingStartedNotification.with(
      recipient: user,
      user: user,
      user_upload_id: user_upload.id,
      filename: "test_document.pdf"
    )

    # Save notification to ensure recipient is set
    notification_started.save!

    puts "\n1. Checking email_notifications_enabled? condition..."
    enabled = notification_started.email_notifications_enabled?(:email)
    puts "   Result: #{enabled ? '✓ ENABLED' : '✗ DISABLED'}"

    if enabled
      puts "\n2. Delivering notification (using deliver for immediate testing)..."
      puts "   Notification params keys: #{notification_started.params.keys.inspect}"
      puts "   Notification recipient available: #{notification_started.respond_to?(:recipient) rescue false}"

      # Test format_for_mail
      begin
        formatted = notification_started.format_for_mail
        puts "   format_for_mail result: #{formatted.inspect}"
        puts "   format_for_mail user: #{formatted[:user]&.id rescue 'nil'}"
      rescue => e
        puts "   ERROR in format_for_mail: #{e.class} - #{e.message}"
        puts "   Backtrace: #{e.backtrace.first(3).join("\n   ")}"
      end

      notification_started.deliver(user)

      # Wait a moment for jobs to process
      sleep 0.5 if ActiveJob::Base.queue_adapter == :inline

      puts "\n3. Checking email deliveries..."
      if ActionMailer::Base.deliveries.any?
        mail = ActionMailer::Base.deliveries.last
        puts "   ✓ Email sent!"
        puts "   To: #{mail.to}"
        puts "   Subject: #{mail.subject}"
        puts "   Body preview: #{mail.body.encoded[0..100]}..."
      else
        puts "   ✗ No email was sent!"
        puts "   This might mean the if: condition failed during delivery"
      end
    else
      puts "\n   ✗ Email notifications are disabled - skipping delivery"
    end

    puts "\n" + "=" * 80
    puts "Testing PsaProcessingCompletedNotification"
    puts "=" * 80

    # Clear deliveries for second test
    ActionMailer::Base.deliveries.clear

    # Test processing completed notification
    notification_completed = PsaProcessingCompletedNotification.with(
      recipient: user,
      user: user,
      user_upload_id: user_upload.id,
      filename: "test_document.pdf"
    )

    # Save notification to ensure recipient is set
    notification_completed.save!

    puts "\n1. Checking email_notifications_enabled? condition..."
    enabled = notification_completed.email_notifications_enabled?(:email)
    puts "   Result: #{enabled ? '✓ ENABLED' : '✗ DISABLED'}"

    if enabled
      puts "\n2. Delivering notification (using deliver for immediate testing)..."
      puts "   Notification params keys: #{notification_completed.params.keys.inspect}"
      puts "   Notification recipient available: #{notification_completed.respond_to?(:recipient) rescue false}"

      notification_completed.deliver(user)

      # Wait a moment for jobs to process
      sleep 0.5 if ActiveJob::Base.queue_adapter == :inline

      puts "\n3. Checking email deliveries..."
      if ActionMailer::Base.deliveries.any?
        mail = ActionMailer::Base.deliveries.last
        puts "   ✓ Email sent!"
        puts "   To: #{mail.to}"
        puts "   Subject: #{mail.subject}"
        puts "   Body preview: #{mail.body.encoded[0..100]}..."
      else
        puts "   ✗ No email was sent!"
        puts "   This might mean the if: condition failed during delivery"
      end
    else
      puts "\n   ✗ Email notifications are disabled - skipping delivery"
    end

    puts "\n" + "=" * 80
    puts "Summary"
    puts "=" * 80
    puts "Total emails sent: #{ActionMailer::Base.deliveries.count}"
    if ActionMailer::Base.deliveries.count > 0
      puts "\n✓ Check your email inbox at: #{user.email}"
    else
      puts "\n✗ No emails were sent. Check the logs above for details."
      puts "\nNote: If using Sidekiq, jobs may be queued. Check Sidekiq dashboard or logs."
    end
    puts "=" * 80

    # Restore original adapter
    ActiveJob::Base.queue_adapter = original_adapter
  end
end
