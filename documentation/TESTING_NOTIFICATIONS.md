# Testing the Notification System Locally

This guide will help you test the task notification system locally.

## Prerequisites

1. **Redis Running**: Make sure Redis is running locally
   ```bash
   # If using Docker
   docker-compose up -d redis sidekiq
   
   # Or if installed locally
   brew services start redis  # macOS
   ```

2. **Database**: Ensure your database is set up
   ```bash
   bundle exec rails db:migrate
   ```

## Quick Testing Steps

### 1. Set Up Test Data
```bash
bundle exec rake test_notifications:setup
```

This creates:
- A test user (`test@example.com`)
- A test transaction
- 3 test tasks:
  - Past due task (due yesterday)
  - Task due tomorrow
  - Task due in 5 days

### 2. Check Test Data Status
```bash
bundle exec rake test_notifications:status
```

### 3. Test Without Sending Emails (Dry Run)
```bash
bundle exec rake test_notifications:test_job
```

### 4. Send Actual Notifications
```bash
bundle exec rake past_due_tasks:send_notifications
```

### 5. List Tasks
```bash
# List all relevant tasks
bundle exec rake past_due_tasks:list_all

# List only past due tasks
bundle exec rake past_due_tasks:list

# List only upcoming tasks
bundle exec rake past_due_tasks:list_upcoming
```

## Manual Testing in Rails Console

### Start Rails Console
```bash
bundle exec rails console
```

### Test the Job
```ruby
# Run the notification job
PastDueTaskNotificationJob.perform_now

# Check what tasks would be processed
past_due_tasks = TransactionTask.joins(:parent_transaction)
                               .includes(:parent_transaction => :user)
                               .where(status: :PAST_DUE, completed: false)
                               .where("due_date < ?", Date.current)

puts "Found #{past_due_tasks.count} past due tasks"
past_due_tasks.each do |task|
  puts "- #{task.name} (due: #{task.due_date})"
end
```

### Test Individual Mailers
```ruby
# Test past due task email
user = User.find_by(email: 'test@example.com')
task = user.transactions.first.transaction_tasks.first

# This will show the email content in the console
PastDueTaskMailer.notification(task: task, user: user, email: user.email).message

# Test upcoming task email
TaskReminderMailer.notification(task: task, user: user, email: user.email, days_until_due: 1).message
```

## Testing Different Scenarios

### Test Past Due Tasks
```ruby
# In Rails console
task = TransactionTask.find_by(name: 'Past Due Test Task')
task.update!(due_date: 2.days.ago)  # Make it more overdue
PastDueTaskNotificationJob.perform_now
```

### Test Upcoming Tasks
```ruby
# In Rails console
task = TransactionTask.find_by(name: 'Due Tomorrow Test Task')
task.update!(due_date: 1.day.from_now)  # Ensure it's due tomorrow
PastDueTaskNotificationJob.perform_now
```

### Test Onboarding Filter
```ruby
# In Rails console
user = User.find_by(email: 'test@example.com')
user.update!(onboarding_completed: false)  # Should not send notifications
PastDueTaskNotificationJob.perform_now

user.update!(onboarding_completed: true)   # Should send notifications
PastDueTaskNotificationJob.perform_now
```

## Email Configuration

### For Local Testing
Make sure your email settings are configured for local testing. You can use:

1. **Letter Opener** (recommended for development):
   Add to your Gemfile:
   ```ruby
   gem 'letter_opener'
   ```
   
   In `config/environments/development.rb`:
   ```ruby
   config.action_mailer.delivery_method = :letter_opener
   config.action_mailer.perform_deliveries = true
   ```

2. **Mailcatcher**:
   ```bash
   gem install mailcatcher
   mailcatcher
   ```

3. **Console Output**:
   In `config/environments/development.rb`:
   ```ruby
   config.action_mailer.delivery_method = :test
   ```

## Clean Up

When you're done testing:
```bash
bundle exec rake test_notifications:cleanup
```

## Troubleshooting

### Redis Connection Issues
```bash
# Check if Redis is running
redis-cli ping
# Should return "PONG"

# If using Docker
docker-compose ps redis
```

### Sidekiq Issues
```bash
# Check Sidekiq logs
docker-compose logs sidekiq

# Or if running locally
bundle exec sidekiq
```

### Database Issues
```bash
# Reset database if needed
bundle exec rails db:reset
bundle exec rake test_notifications:setup
```

## Expected Behavior

When you run the notification job, you should see:

1. **Past Due Tasks**: Red-styled emails with "Mark as Complete" buttons
2. **Due Tomorrow**: Orange-styled emails with "High Priority" badges
3. **Due in 5 Days**: Blue-styled emails with "Upcoming" badges

The system will only send emails to users who:
- Have completed onboarding (`onboarding_completed: true`)
- Have a valid email address
- Have tasks that match the notification criteria
