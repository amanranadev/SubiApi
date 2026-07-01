class Client < ApplicationRecord
  belongs_to :user
  belongs_to :team, optional: true

  validates :name, :email, presence: true
  validates :email, uniqueness: { scope: :user_id }
  validates :phone, :address, :city, :state, :zip_code, presence: true

  # Optional: Add scope to find clients by user/team
  scope :for_user, ->(user) { where(user: user) }
  scope :for_team, ->(team) { where(team: team) }
end
