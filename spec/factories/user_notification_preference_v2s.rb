FactoryBot.define do
  factory :user_notification_preference_v2 do
    user
    notification_type { 'transaction_status_updates' }
    title { 'Transaction Status Updates' }
    description { 'Transaction progress, key milestones, and status changes.' }
    email_enabled { true }
    sms_enabled { true }
    in_app_enabled { true }
    push_enabled { false }
    frequency { 'realTime' }

    trait :sms_disabled do
      sms_enabled { false }
    end

    trait :email_disabled do
      email_enabled { false }
    end

    trait :task_deadline_reminders do
      notification_type { 'task_deadline_reminders' }
      title { 'Task and Deadline Reminders' }
      description { 'Task updates, upcoming deadlines, and overdue alerts.' }
    end

    trait :performance_insights do
      notification_type { 'performance_insights' }
      title { 'Performance & Insights' }
      description { 'Summaries of progress, tasks, and productivity.' }
      sms_enabled { false }
      frequency { 'dailyDigest' }
    end

    trait :account_notifications do
      notification_type { 'account_notifications' }
      title { 'Account Notifications' }
      description { 'Account changes, security alerts, and platform updates.' }
      sms_enabled { false }
    end
  end
end
