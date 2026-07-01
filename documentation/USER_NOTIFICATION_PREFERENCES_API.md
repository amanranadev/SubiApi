# User Notification Preferences API

This API allows users to manage their notification preferences for different types of notifications.

## Endpoints

### Get User Notification Preferences
```
GET /user_notification_preferences
```

**Response:**
```json
{
  "preferences": [
    {
      "id": "uuid",
      "notification_type": "transaction_status_updates",
      "title": "Transaction Status Updates",
      "description": "Transaction progress, key milestones, and status changes.",
      "email_enabled": true,
      "sms_enabled": true,
      "in_app_enabled": true,
      "push_enabled": false,
      "frequency": "realTime",
      "frequency_display": "Real-time",
      "frequency_description": "Get notifications as they happen.",
      "enabled_methods": ["Email", "SMS", "In-App"],
      "created_at": "2024-01-13T10:00:00Z",
      "updated_at": "2024-01-13T10:00:00Z"
    }
  ]
}
```

### Get Single Preference
```
GET /user_notification_preferences/:id
```

### Create New Preference
```
POST /user_notification_preferences
```

**Request Body:**
```json
{
  "user_notification_preference": {
    "notification_type": "transaction_status_updates",
    "title": "Transaction Status Updates",
    "description": "Transaction progress, key milestones, and status changes.",
    "email_enabled": true,
    "sms_enabled": true,
    "in_app_enabled": true,
    "push_enabled": false,
    "frequency": "realTime"
  }
}
```

### Update Preference
```
PUT /user_notification_preferences/:id
```

**Request Body:**
```json
{
  "user_notification_preference": {
    "email_enabled": false,
    "sms_enabled": true,
    "frequency": "dailyDigest"
  }
}
```

### Delete Preference
```
DELETE /user_notification_preferences/:id
```

### Initialize Default Preferences
```
POST /user_notification_preferences/initialize_defaults
```

This creates default notification preferences for a user if they don't already exist.

**Response:**
```json
{
  "message": "Default notification preferences created successfully",
  "preferences": [
    {
      "id": "uuid",
      "notification_type": "transaction_status_updates",
      "title": "Transaction Status Updates",
      "description": "Transaction progress, key milestones, and status changes.",
      "email_enabled": true,
      "sms_enabled": true,
      "in_app_enabled": true,
      "push_enabled": false,
      "frequency": "realTime",
      "frequency_display": "Real-time",
      "frequency_description": "Get notifications as they happen.",
      "enabled_methods": ["Email", "SMS", "In-App"],
      "created_at": "2024-01-13T10:00:00Z",
      "updated_at": "2024-01-13T10:00:00Z"
    }
  ]
}
```

### Bulk Update Preferences
```
PUT /user_notification_preferences/bulk_update
```

**Request Body:**
```json
{
  "preferences": [
    {
      "notification_type": "transaction_status_updates",
      "email_enabled": true,
      "sms_enabled": false,
      "in_app_enabled": true,
      "push_enabled": false,
      "frequency": "dailyDigest"
    },
    {
      "notification_type": "task_deadline_reminders",
      "email_enabled": true,
      "sms_enabled": true,
      "in_app_enabled": true,
      "push_enabled": false,
      "frequency": "realTime"
    }
  ]
}
```

## Notification Types

- `transaction_status_updates` - Transaction Status Updates
- `task_deadline_reminders` - Task and Deadline Reminders
- `performance_insights` - Performance & Insights
- `account_notifications` - Account Notifications

## Delivery Methods

- `email_enabled` - Email notifications
- `sms_enabled` - SMS notifications
- `in_app_enabled` - In-app notifications
- `push_enabled` - Push notifications

## Frequency Options

- `realTime` - Real-time notifications
- `dailyDigest` - Daily digest
- `weeklyDigest` - Weekly digest

## Frontend Integration

The API is designed to work with the frontend data structure:

```typescript
const METHOD_OPTIONS: MethodType[] = ['Email', 'SMS']

const DEFAULT_DELIVERY_METHODS: DeliveryMethod[] = [
  {
    title: 'Transaction Status Updates',
    description: 'Transaction progress, key milestones, and status changes.',
    methods: ['Email', 'SMS'],
  },
  {
    title: 'Task and Deadline Reminders',
    description: 'Task updates, upcoming deadlines, and overdue alerts.',
    methods: ['Email', 'SMS'],
  },
  {
    title: 'Performance & Insights',
    description: 'Summaries of progress, tasks, and productivity.',
    methods: ['Email'],
  },
  {
    title: 'Account Notifications',
    description: 'Account changes, security alerts, and platform updates.',
    methods: ['Email'],
  },
]

const DEFAULT_FREQUENCY: FrequencyOption[] = [
  {
    id: 'realTime',
    title: 'Real-time',
    description: 'Get notifications as they happen.',
    checked: true,
  },
  {
    id: 'dailyDigest',
    title: 'Daily Digest',
    description: 'Receive a daily summary every morning.',
    checked: true,
  },
  {
    id: 'weeklyDigest',
    title: 'Weekly Digest',
    description: 'Receive a weekly overview every Monday morning.',
    checked: true,
  },
]
```

## Authentication

All endpoints require authentication. Include the JWT token in the Authorization header:

```
Authorization: Bearer <jwt_token>
```
