# Twilio SMS Integration

This document describes the Twilio SMS integration for sending SMS notifications to users based on their notification preferences.

## Overview

The SMS integration allows users to receive SMS notifications for various events in the SubiAPI system, including:
- Transaction due date reminders
- Task completion notifications
- Document upload alerts
- Team activity updates

## Components

### 1. TwilioSmsService

Located at `app/services/twilio_sms_service.rb`, this service handles the actual SMS sending functionality.

**Key Methods:**
- `send_sms(to_phone_number, message)` - Sends an SMS to a specific phone number
- `send_notification_sms(user, notification_type, message_data)` - Sends a formatted notification SMS

### 2. SmsDeliveryMethod

Located at `app/notifications/sms_delivery_method.rb`, this is a Noticed gem delivery method that integrates with the notification system.

**Features:**
- Automatically checks user SMS preferences
- Validates phone number presence
- Formats messages based on notification type
- Integrates with existing notification triggers

### 3. Updated Notification Classes

The following notification classes have been updated to support SMS delivery:
- `TransactionDueDateNotification`
- `TaskCompletionNotification`
- `DocumentUploadNotification`
- `TeamActivityNotification`

Each class now includes:
```ruby
deliver_by :sms, class: "SmsDeliveryMethod", if: :sms_notifications_enabled?
```

## Configuration

### 1. Twilio Credentials

Add the following to your Rails credentials:

```yaml
twilio:
  account_sid: "your_twilio_account_sid"
  auth_token: "your_twilio_auth_token"
  phone_number: "+1234567890"  # Your Twilio phone number
```

### 2. User Phone Numbers

Users can add phone numbers through the existing `UserPhoneNumber` model. The system uses the first phone number as the primary number for SMS notifications.

### 3. User Notification Preferences

SMS preferences are managed through the `UserNotificationPreferenceV2` model. Users can enable/disable SMS notifications for each notification type:

- `transaction_status_updates`
- `task_deadline_reminders`
- `performance_insights`
- `account_notifications`

## Usage

### Automatic SMS Notifications

SMS notifications are sent automatically when:
1. A notification trigger is activated
2. The user has SMS enabled for that notification type
3. The user has a valid phone number
4. The system is not in development mode

### Manual SMS Sending

You can send SMS notifications manually using the TwilioSmsService:

```ruby
service = TwilioSmsService.new

# Send a simple SMS
result = service.send_sms('+1234567890', 'Hello from SubiAPI!')

# Send a formatted notification SMS
result = service.send_notification_sms(
  user,
  'transaction_status_updates',
  {
    property_address: '123 Main St',
    days_until_due: 3
  }
)
```

## Message Formatting

The system automatically formats SMS messages based on notification type:

### Transaction Due Date
```
🏠 SubiAPI Alert: Transaction due in 3 days for 123 Main St. Please check your dashboard for details.
```

### Task Completion
```
✅ SubiAPI Update: 'Review Contract' has been completed by John Doe. Check your dashboard for more details.
```

### Document Upload
```
📄 SubiAPI Alert: New document 'Purchase Agreement.pdf' uploaded by Jane Smith. Check your dashboard to review.
```

### Team Activity
```
👥 SubiAPI Update: New task completion in Sales Team. Check your dashboard for details.
```

## Development Mode

SMS notifications are automatically disabled in development mode to prevent accidental charges. To enable SMS in development, you would need to modify the `SmsDeliveryMethod` class.

## Testing

The integration includes comprehensive tests for the `TwilioSmsService`:

```bash
bundle exec rspec spec/services/twilio_sms_service_spec.rb
```

## Error Handling

The service includes robust error handling for:
- Invalid phone numbers
- Empty messages
- Twilio API errors
- Missing credentials
- Network issues

All errors are logged and return structured error responses.

## Security Considerations

1. **Phone Number Validation**: Only valid international phone numbers are accepted
2. **Rate Limiting**: Consider implementing rate limiting for SMS sending
3. **Cost Control**: Monitor SMS usage to control costs
4. **User Consent**: Ensure users have opted in to receive SMS notifications

## Monitoring

Monitor SMS delivery through:
- Rails logs for delivery attempts and errors
- Twilio console for delivery status and costs
- Application metrics for SMS usage patterns

## Future Enhancements

Potential improvements:
1. SMS delivery status tracking
2. User opt-out functionality
3. SMS templates management
4. International number formatting
5. Delivery time optimization
6. Cost tracking and alerts
