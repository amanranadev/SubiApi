namespace :past_due_tasks do
  desc "Send notifications for past due tasks"
  task send_notifications: :environment do
    puts "Starting task notification process (past due and upcoming)..."

    begin
      PastDueTaskNotificationJob.perform_now
      puts "Task notifications completed successfully!"
    rescue => e
      puts "Error processing task notifications: #{e.message}"
      puts e.backtrace.join("\n")
      exit 1
    end
  end

  desc "List all past due tasks without sending notifications"
  task list: :environment do
    puts "Finding past due tasks..."

    past_due_tasks = TransactionTask.joins(:parent_transaction)
                                   .includes(parent_transaction: :user)
                                   .where(status: :PAST_DUE, completed: false)
                                   .where("due_date < ?", Date.current)
                                   .where(parent_transactions: { deleted: false, is_active: true })

    if past_due_tasks.empty?
      puts "No past due tasks found."
    else
      puts "Found #{past_due_tasks.count} past due tasks:"
      puts "-" * 80

      past_due_tasks.each do |task|
        user = task.parent_transaction.user
        days_overdue = (Date.current - task.due_date.to_date).to_i
        puts "Task ID: #{task.id}"
        puts "Name: #{task.name}"
        puts "Transaction: #{task.parent_transaction.address}"
        puts "User: #{user.name || user.email}"
        puts "Due Date: #{task.due_date.strftime("%B %d, %Y")}"
        puts "Days Overdue: #{days_overdue}"
        puts "-" * 40
      end
    end
  end

  desc "List upcoming tasks (5 days and 1 day before due)"
  task list_upcoming: :environment do
    puts "Finding upcoming tasks..."

    # Tasks due in 5 days
    five_day_tasks = TransactionTask.joins(:parent_transaction)
                                   .includes(parent_transaction: :user)
                                   .where(completed: false)
                                   .where("due_date = ?", 5.days.from_now.to_date)
                                   .where(parent_transactions: { deleted: false, is_active: true })

    # Tasks due in 1 day
    one_day_tasks = TransactionTask.joins(:parent_transaction)
                                  .includes(parent_transaction: :user)
                                  .where(completed: false)
                                  .where("due_date = ?", 1.day.from_now.to_date)
                                  .where(parent_transactions: { deleted: false, is_active: true })

    if five_day_tasks.empty? && one_day_tasks.empty?
      puts "No upcoming tasks found."
    else
      if five_day_tasks.any?
        puts "Found #{five_day_tasks.count} tasks due in 5 days:"
        puts "-" * 80

        five_day_tasks.each do |task|
          user = task.parent_transaction.user
          puts "Task ID: #{task.id}"
          puts "Name: #{task.name}"
          puts "Transaction: #{task.parent_transaction.address}"
          puts "User: #{user.name || user.email}"
          puts "Due Date: #{task.due_date.strftime("%B %d, %Y")}"
          puts "Days Until Due: 5"
          puts "-" * 40
        end
      end

      if one_day_tasks.any?
        puts "Found #{one_day_tasks.count} tasks due tomorrow:"
        puts "-" * 80

        one_day_tasks.each do |task|
          user = task.parent_transaction.user
          puts "Task ID: #{task.id}"
          puts "Name: #{task.name}"
          puts "Transaction: #{task.parent_transaction.address}"
          puts "User: #{user.name || user.email}"
          puts "Due Date: #{task.due_date.strftime("%B %d, %Y")}"
          puts "Days Until Due: 1"
          puts "-" * 40
        end
      end
    end
  end

  desc "List all tasks (past due, upcoming, and current)"
  task list_all: :environment do
    puts "Finding all relevant tasks..."

    # Past due tasks
    past_due_tasks = TransactionTask.joins(:parent_transaction)
                                   .includes(parent_transaction: :user)
                                   .where(status: :PAST_DUE, completed: false)
                                   .where("due_date < ?", Date.current)
                                   .where(parent_transactions: { deleted: false, is_active: true })

    # Tasks due in 5 days
    five_day_tasks = TransactionTask.joins(:parent_transaction)
                                   .includes(parent_transaction: :user)
                                   .where(completed: false)
                                   .where("due_date = ?", 5.days.from_now.to_date)
                                   .where(parent_transactions: { deleted: false, is_active: true })

    # Tasks due in 1 day
    one_day_tasks = TransactionTask.joins(:parent_transaction)
                                  .includes(parent_transaction: :user)
                                  .where(completed: false)
                                  .where("due_date = ?", 1.day.from_now.to_date)
                                  .where(parent_transactions: { deleted: false, is_active: true })

    total_tasks = past_due_tasks.count + five_day_tasks.count + one_day_tasks.count

    if total_tasks == 0
      puts "No relevant tasks found."
    else
      puts "Found #{total_tasks} relevant tasks:"
      puts "=" * 80

      if past_due_tasks.any?
        puts "\n📛 PAST DUE TASKS (#{past_due_tasks.count}):"
        puts "-" * 40
        past_due_tasks.each do |task|
          user = task.parent_transaction.user
          days_overdue = (Date.current - task.due_date.to_date).to_i
          puts "• #{task.name} - #{task.parent_transaction.address}"
          puts "  User: #{user.name || user.email} | Due: #{task.due_date.strftime("%B %d, %Y")} | Overdue: #{days_overdue} days"
        end
      end

      if one_day_tasks.any?
        puts "\n🚨 DUE TOMORROW (#{one_day_tasks.count}):"
        puts "-" * 40
        one_day_tasks.each do |task|
          user = task.parent_transaction.user
          puts "• #{task.name} - #{task.parent_transaction.address}"
          puts "  User: #{user.name || user.email} | Due: #{task.due_date.strftime("%B %d, %Y")}"
        end
      end

      if five_day_tasks.any?
        puts "\n📅 DUE IN 5 DAYS (#{five_day_tasks.count}):"
        puts "-" * 40
        five_day_tasks.each do |task|
          user = task.parent_transaction.user
          puts "• #{task.name} - #{task.parent_transaction.address}"
          puts "  User: #{user.name || user.email} | Due: #{task.due_date.strftime("%B %d, %Y")}"
        end
      end
    end
  end
end
