class Checklist < ApplicationRecord
  belongs_to :user, optional: true
  belongs_to :team, optional: true
  has_many :checklist_tasks, dependent: :destroy

  accepts_nested_attributes_for :checklist_tasks, allow_destroy: true

  validates :name, presence: true

  scope :global, -> { where(is_global: true) }
  scope :for_user, ->(user) { where(user: user) }
  scope :for_team, ->(team) { where(team: team) }
  scope :accessible_by_user, ->(user) {
    where(is_global: true)
      .or(where(user: user))
      .or(where(team_id: user.teams.pluck(:id)))
  }
end
