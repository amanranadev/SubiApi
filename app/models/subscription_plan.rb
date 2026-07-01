class SubscriptionPlan < ApplicationRecord
  has_many :users

  FREE = "FREE"
  PREMIUM_MONTHLY = "PREMIUM_MONTHLY"
  PREMIUM_YEARLY = "PREMIUM_YEARLY"

  def self.free
    find_by(name: FREE)
  end

  def self.premium_monthly
    find_by(name: PREMIUM_MONTHLY)
  end

  def self.premium_yearly
    find_by(name: PREMIUM_YEARLY)
  end
end
