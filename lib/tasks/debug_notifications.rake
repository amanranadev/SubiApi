namespace :debug_notifications do
  desc "Debug why notifications aren't being sent"
  task investigate: :environment do
    puts "🔍 Investigating notification issues..."
    puts "=" * 60

    # Find past due tasks
    # Exclude tasks from deleted or inactive transactions
    past_due_tasks = TransactionTask.joins(:parent_transaction)
                                   .includes(parent_transaction: :user)
                                   .where(status: :PAST_DUE, completed: false)
                                   .where("due_date < ?", Date.current)
                                   .where(parent_transactions: { deleted: false, is_active: true })

    puts "📋 Found #{past_due_tasks.count} past due tasks"
    puts

    past_due_tasks.each_with_index do |task, index|
      user = task.parent_transaction.user
      puts "Task #{index + 1}: #{task.name}"
      puts "  - Due Date: #{task.due_date}"
      puts "  - Status: #{task.status}"
      puts "  - Completed: #{task.completed}"
      puts "  - User: #{user.name || user.email}"
      puts "  - User Email: #{user.email}"
      puts "  - Onboarding Completed: #{user.onboarding_completed?}"
      puts "  - Email Present: #{user.email.present?}"

      # Check if user meets criteria
      meets_criteria = user.onboarding_completed? && user.email.present?
      puts "  - Meets Notification Criteria: #{meets_criteria ? '✅ YES' : '❌ NO'}"

      if !meets_criteria
        puts "  - ❌ REASON:"
        puts "    - Onboarding not completed" unless user.onboarding_completed?
        puts "    - No email address" unless user.email.present?
      end

      puts "-" * 40
    end

    puts "\n🔧 Testing email delivery..."
    puts "=" * 60

    # Test with first past due task
    if past_due_tasks.any?
      task = past_due_tasks.first
      user = task.parent_transaction.user

      puts "Testing email delivery for:"
      puts "  - Task: #{task.name}"
      puts "  - User: #{user.email}"
      puts "  - Onboarding: #{user.onboarding_completed?}"

      if user.onboarding_completed? && user.email.present?
        puts "\n📧 Attempting to send test email..."
        begin
          # Test the mailer directly
          email = PastDueTaskMailer.notification(
            task: task,
            user: user,
            email: user.email
          )

          puts "✅ Email object created successfully"
          puts "  - To: #{email.to}"
          puts "  - Subject: #{email.subject}"
          puts "  - Headers: #{email.headers}"

          # Try to deliver
          puts "\n📤 Attempting to deliver email..."
          email.deliver_now
          puts "✅ Email delivered successfully!"

        rescue => e
          puts "❌ Error sending email: #{e.message}"
          puts "Backtrace: #{e.backtrace.first(3).join("\n")}"
        end
      else
        puts "❌ User doesn't meet criteria for notifications"
      end
    else
      puts "❌ No past due tasks found to test with"
    end

    puts "\n🔍 Additional Debug Info:"
    puts "=" * 60

    # Check mailer configuration
    puts "Mailer Configuration:"
    puts "  - Default From: #{ActionMailer::Base.default[:from]}"
    puts "  - Delivery Method: #{ActionMailer::Base.delivery_method}"
    puts "  - Perform Deliveries: #{ActionMailer::Base.perform_deliveries}"

    # Check environment
    puts "\nEnvironment:"
    puts "  - Rails Environment: #{Rails.env}"
    puts "  - Database: #{ActiveRecord::Base.connection.adapter_name}"

    # Check Redis/Sidekiq
    begin
      Redis.new.ping
      puts "  - Redis: ✅ Connected"
    rescue => e
      puts "  - Redis: ❌ Not connected - #{e.message}"
    end
  end

  desc "Test email delivery method"
  task test_email: :environment do
    puts "🧪 Testing email delivery method..."

    # Find a user with completed onboarding
    user = User.where(onboarding_completed: true).where.not(email: nil).first

    if user.nil?
      puts "❌ No users found with completed onboarding and email"
      return
    end

    puts "Using user: #{user.email}"

    # Create a test task
    transaction = user.transactions.first || user.transactions.create!(
      address: "Test Address",
      amount: 100000,
      description: "Test Transaction",
      date: Date.current,
      transaction_category: "PSA"
    )

    task = transaction.transaction_tasks.create!(
      name: "Debug Test Task",
      due_date: 1.day.ago,
      description: "Test task for debugging",
      completed: false
    )

    puts "Created test task: #{task.name}"

    begin
      puts "\n📧 Testing PastDueTaskMailer..."
      email = PastDueTaskMailer.notification(
        task: task,
        user: user,
        email: user.email
      )

      puts "✅ Email object created"
      puts "  - To: #{email.to}"
      puts "  - Subject: #{email.subject}"

      # Show email content preview
      puts "\n📄 Email Content Preview:"
      puts "=" * 40
      puts email.body.to_s[0..500] + "..."
      puts "=" * 40

      puts "\n📤 Delivering email..."
      email.deliver_now
      puts "✅ Email delivered successfully!"

    rescue => e
      puts "❌ Error: #{e.message}"
      puts e.backtrace.first(5).join("\n")
    end
  end
end
