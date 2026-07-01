# Notification System Documentation

This document describes the notification system built with the [Noticed gem](https://github.com/excid3/noticed) and Sidekiq for sending emails to users based on configured triggers.

## Overview

The notification system consists of:

1. **NotificationTriggerJob** - A Sidekiq job that processes triggers and sends emails
2. **NotificationTriggerService** - Service class for managing triggers
3. **NotificationMailer** - Handles email delivery
4. **Noticed Notification Classes** - For in-app notifications
5. **API Endpoints** - For managing triggers via REST API

## Trigger Types

The system supports four main trigger types:

### 1. Transaction Due Date (`transaction_due_date`)
Triggers when transactions have upcoming due dates.

**Conditions:**
- `days_ahead` (integer, 1-30): Number of days ahead to check for due dates

**Example:**
```json
{
  "days_ahead": 7
}
```

### 2. Task Completion (`task_completion`)
Triggers when tasks have been completed recently.

**Conditions:**
- `hours_since` (integer, 1-168): Hours since task completion to trigger

**Example:**
```json
{
  "hours_since": 24
}
```

### 3. Document Upload (`document_upload`)
Triggers when new documents have been uploaded.

**Conditions:**
- `hours_since` (integer, 1-168): Hours since document upload to trigger

**Example:**
```json
{
  "hours_since": 24
}
```

### 4. Team Activity (`team_activity`)
Triggers when there has been team activity.

**Conditions:**
- `hours_since` (integer, 1-168): Hours since team activity to trigger

**Example:**
```json
{
  "hours_since": 24
}
```

## Scheduled Jobs

The system runs automatically via Sidekiq-cron:

- **Daily at 9:00 AM**: `NotificationTriggerJob` processes all triggers
- **Daily at 6:00 PM**: `NotificationTriggerJob` processes all triggers (evening run)

## API Endpoints

### List Triggers
```
GET /teams/:team_id/notification_triggers
```

### Create Trigger
```
POST /teams/:team_id/notification_triggers
```

**Request Body:**
```json
{
  "notification_trigger": {
    "team_notification_type_id": "uuid",
    "trigger_type": "transaction_due_date",
    "trigger_condition": {
      "days_ahead": 7
    },
    "description": "Weekly due date reminder",
    "priority": 1,
    "is_active": true
  }
}
```

### Update Trigger
```
PUT /teams/:team_id/notification_triggers/:id
```

### Delete Trigger
```
DELETE /teams/:team_id/notification_triggers/:id
```

### Activate/Deactivate Trigger
```
POST /teams/:team_id/notification_triggers/:id/activate
POST /teams/:team_id/notification_triggers/:id/deactivate
```

### Process Triggers Manually
```
POST /teams/:team_id/notification_triggers/process
```

### Get Statistics
```
GET /teams/:team_id/notification_triggers/stats
```

## Rake Tasks

### Process All Triggers
```bash
rake notifications:process_all
```

### Process Specific Trigger Type
```bash
rake notifications:process_type[transaction_due_date]
```

### Process Team Triggers
```bash
rake notifications:process_team[team_id]
```

### Show Statistics
```bash
rake notifications:stats
# or for specific team
rake notifications:stats[team_id]
```

### Create Sample Trigger
```bash
rake notifications:create_sample[team_id,transaction_due_date]
```

### Test Email Delivery
```bash
rake notifications:test_email[trigger_id]
```

## Manual Job Execution

You can also trigger the job manually in your code:

```ruby
# Process all triggers
NotificationTriggerService.process_all_triggers

# Process specific trigger type
NotificationTriggerService.process_trigger_type("transaction_due_date")

# Process team triggers
NotificationTriggerService.process_team_triggers(team_id)

# Create a trigger
NotificationTriggerService.create_trigger(
  team: team,
  notification_type: notification_type,
  trigger_type: "transaction_due_date",
  conditions: { "days_ahead" => 7 },
  description: "Weekly reminder",
  priority: 1
)
```

## Email Templates

The system includes HTML email templates for each trigger type:

- `app/views/notification_mailer/trigger_notification_transaction_due_date.html.erb`
- `app/views/notification_mailer/trigger_notification_task_completion.html.erb`
- `app/views/notification_mailer/trigger_notification_document_upload.html.erb`
- `app/views/notification_mailer/trigger_notification_team_activity.html.erb`

## User Preferences

The system respects user notification preferences stored in the `user_notification_preferences` table:

- `email_enabled`: Whether email notifications are enabled
- `sms_enabled`: Whether SMS notifications are enabled
- `in_app_enabled`: Whether in-app notifications are enabled
- `push_enabled`: Whether push notifications are enabled
- `digest_frequency`: How often to send digest notifications

## In-App Notifications

The system also creates in-app notifications using the Noticed gem:

- `TransactionDueDateNotification`
- `TaskCompletionNotification`
- `DocumentUploadNotification`
- `TeamActivityNotification`

These notifications are stored in the `noticed_notifications` table and can be displayed in your frontend.

## Configuration

### Sidekiq Configuration

The notification job uses the `notifications` queue. Make sure your Sidekiq workers are configured to process this queue:

```ruby
# config/sidekiq.yml
:queues:
  - [default, 1]
  - [notifications, 2]
  - [mailers, 1]
```

### Email Configuration

Ensure your email configuration is set up in `config/environments/production.rb`:

```ruby
config.action_mailer.smtp_settings = {
  user_name: Rails.application.credentials.dig(:smtp, :user_name),
  password: Rails.application.credentials.dig(:smtp, :password),
  address: "email-smtp.us-east-1.amazonaws.com",
  port: 587,
  authentication: :plain
}
```

## Monitoring and Debugging

### Logs

The system logs all activities to Rails logs:

```ruby
Rails.logger.info "Processing notification triggers for team #{team_id}"
Rails.logger.error "Failed to send email notification: #{e.message}"
```

### Job Status

You can monitor job status through Sidekiq web interface or logs.

### Testing

Use the provided Rake tasks to test the system:

```bash
# Test email delivery
rake notifications:test_email[trigger_id]

# Create sample data
rake notifications:create_sample[team_id,transaction_due_date]
```

## Best Practices

1. **Test Triggers**: Always test triggers with sample data before deploying to production
2. **Monitor Performance**: Watch for job queue backlogs and processing times
3. **User Preferences**: Always respect user notification preferences
4. **Error Handling**: The system includes comprehensive error handling and logging
5. **Rate Limiting**: Consider implementing rate limiting for email delivery
6. **Unsubscribe**: Include unsubscribe links in email templates

## Troubleshooting

### Common Issues

1. **Emails not sending**: Check SMTP configuration and credentials
2. **Jobs not processing**: Verify Sidekiq is running and processing the notifications queue
3. **Triggers not firing**: Check trigger conditions and user preferences
4. **Performance issues**: Monitor database queries and consider adding indexes

### Debug Commands

```bash
# Check Sidekiq status
bundle exec sidekiq -C config/sidekiq.yml

# View job queue
bundle exec sidekiq -C config/sidekiq.yml -q notifications

# Check trigger statistics
rake notifications:stats

# Test specific trigger
rake notifications:test_email[trigger_id]
```
