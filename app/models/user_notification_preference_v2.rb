class UserNotificationPreferenceV2 < ApplicationRecord
  self.table_name = "user_notification_preferences_v2"

  belongs_to :user

  # Notification types enum
  enum :notification_type, {
    transaction_status_updates: "transaction_status_updates",
    task_deadline_reminders: "task_deadline_reminders",
    performance_insights: "performance_insights",
    account_notifications: "account_notifications"
  }

  # Frequency options enum
  enum :frequency, {
    real_time: "realTime",
    daily_digest: "dailyDigest",
    weekly_digest: "weeklyDigest"
  }

  # Validations
  validates :notification_type, presence: true
  validates :title, presence: true
  validates :frequency, presence: true
  validates :user_id, uniqueness: { scope: :notification_type }

  # Scopes
  scope :for_user, ->(user) { where(user: user) }
  scope :by_type, ->(type) { where(notification_type: type) }
  scope :email_enabled, -> { where(email_enabled: true) }
  scope :sms_enabled, -> { where(sms_enabled: true) }

  # Class methods
  def self.default_preferences_for_user(user)
    default_preferences = [
      {
        notification_type: "transaction_status_updates",
        title: "Transaction Status Updates",
        description: "Transaction progress, key milestones, and status changes.",
        email_enabled: true,
        sms_enabled: true,
        in_app_enabled: true,
        push_enabled: false,
        frequency: "realTime"
      },
      {
        notification_type: "task_deadline_reminders",
        title: "Task and Deadline Reminders",
        description: "Task updates, upcoming deadlines, and overdue alerts.",
        email_enabled: true,
        sms_enabled: true,
        in_app_enabled: true,
        push_enabled: false,
        frequency: "realTime"
      },
      {
        notification_type: "performance_insights",
        title: "Performance & Insights",
        description: "Summaries of progress, tasks, and productivity.",
        email_enabled: true,
        sms_enabled: false,
        in_app_enabled: true,
        push_enabled: false,
        frequency: "dailyDigest"
      },
      {
        notification_type: "account_notifications",
        title: "Account Notifications",
        description: "Account changes, security alerts, and platform updates.",
        email_enabled: true,
        sms_enabled: false,
        in_app_enabled: true,
        push_enabled: false,
        frequency: "realTime"
      }
    ]

    default_preferences.map do |pref_data|
      create!(pref_data.merge(user: user))
    end
  end

  # Instance methods
  def enabled_methods
    methods = []
    methods << "Email" if email_enabled?
    methods << "SMS" if sms_enabled?
    methods << "In-App" if in_app_enabled?
    methods << "Push" if push_enabled?
    methods
  end

  def frequency_display
    case frequency
    when "realTime"
      "Real-time"
    when "dailyDigest"
      "Daily Digest"
    when "weeklyDigest"
      "Weekly Digest"
    else
      frequency.humanize
    end
  end

  def frequency_description
    case frequency
    when "realTime"
      "Get notifications as they happen."
    when "dailyDigest"
      "Receive a daily summary every morning."
    when "weeklyDigest"
      "Receive a weekly overview every Monday morning."
    else
      ""
    end
  end
end
