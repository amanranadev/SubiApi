class NotificationTrigger < ApplicationRecord
  belongs_to :team
  belongs_to :team_notification_type

  validates :trigger_type, presence: true
  validates :trigger_condition, presence: true

  scope :active, -> { where(is_active: true) }
  scope :by_trigger_type, ->(type) { where(trigger_type: type) }
  scope :by_priority, -> { order(:priority, :created_at) }
end
