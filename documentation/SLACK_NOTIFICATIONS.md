# Slack Notifications for Document Processing

This system now sends Slack notifications for all document processing events, including success and failure notifications.

## 🚀 **What Gets Notified**

### **Document Extraction Events**
- ✅ **Success**: Text extraction completed, AI analysis queued
- ❌ **Failure**: Text extraction failed with error details

### **AI Analysis Events**
- 🤖 **Success**: AI analysis completed, transaction data extracted
- 💥 **Failure**: AI analysis failed with error details

## 🔧 **Setup Required**

### **1. Environment Variable**
Add this to your `.env` file:
```bash
SLACK_WEBHOOK_URL=https://hooks.slack.com/services/YOUR/WEBHOOK/URL
```

### **2. Create Slack Webhook**
1. Go to [Slack API Apps](https://api.slack.com/apps)
2. Create a new app or use existing
3. Enable "Incoming Webhooks"
4. Create a webhook for your channel
5. Copy the webhook URL to your `.env` file

## 📱 **Slack Message Format**

### **Success Notifications**
- **Color**: Green (✅)
- **Content**: User, filename, processing details, next steps

### **Error Notifications**
- **Color**: Red (❌)
- **Content**: User, filename, error message, troubleshooting tips

## 🎯 **Notification Triggers**

| Event | When Sent | Recipients | Channel |
|-------|------------|------------|---------|
| **Extraction Success** | Text extraction completes | Team members | Team's Slack channel |
| **Extraction Failure** | Text extraction fails | Team members | Team's Slack channel |
| **AI Analysis Success** | AI processing completes | Team members | Team's Slack channel |
| **AI Analysis Failure** | AI processing fails | Team members | Team's Slack channel |

## 🔄 **How It Works**

1. **Job executes** (extraction or AI analysis)
2. **Notification triggered** based on success/failure
3. **Team identified** from user's team membership
4. **Slack message sent** to team's channel via webhook
5. **Email notification** also sent if enabled

## 🛠️ **Customization**

### **Message Content**
Edit the notification classes in `app/notifications/` to customize:
- Message format
- Emoji usage
- Field layout
- Color schemes

### **Delivery Conditions**
Modify the `slack_notifications_enabled?` method to add custom logic:
- Time-based delivery
- User preference checks
- Team-specific rules

## 🧪 **Testing**

### **Test Notifications**
```ruby
# In Rails console
user = User.first
team = user.teams.first

# Test extraction success
DocumentExtractionCompletedNotification.with(
  user: user,
  team: team,
  user_upload_id: "test-123",
  filename: "test.pdf",
  text_length: 1000,
  scanned: false,
  notification_data: { team_id: team.id }
).deliver(team.users)

# Test AI analysis success
AiAnalysisCompletedNotification.with(
  user: user,
  team: team,
  user_upload_id: "test-123",
  filename: "test.pdf",
  processing_time: "2.5s",
  notification_data: { team_id: team.id }
).deliver(team.users)
```

### **Check Webhook**
```bash
# Test webhook URL
curl -X POST $SLACK_WEBHOOK_URL \
  -H 'Content-type: application/json' \
  -d '{"text":"Test notification from SubiAPI"}'
```

## 🚨 **Troubleshooting**

### **Common Issues**
1. **No notifications**: Check `SLACK_WEBHOOK_URL` environment variable
2. **Permission errors**: Verify Slack app has webhook permissions
3. **Channel issues**: Ensure webhook is configured for correct channel

### **Debug Mode**
Enable detailed logging:
```ruby
# In Rails console
Rails.logger.level = Logger::DEBUG
```

## 📊 **Monitoring**

### **Log Entries**
Look for these log messages:
- `"Slack notification sent successfully"`
- `"Failed to send Slack notification: [error]"`
- `"Error sending Slack notification: [error]"`

### **Metrics**
Track notification delivery rates and failures for system health monitoring.
