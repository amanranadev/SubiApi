class TeamNotificationType < ApplicationRecord
  belongs_to :team
  belongs_to :created_by_user, class_name: "User", optional: true
  has_many :notification_triggers
  has_many :team_notification_templates

  validates :name, presence: true, uniqueness: { scope: :team_id }
  validates :category, presence: true

  scope :active, -> { where(default_enabled: true) }
  scope :by_category, ->(category) { where(category: category) }
end
