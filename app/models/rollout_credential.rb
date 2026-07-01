# frozen_string_literal: true

# Stores Rollout integration credentials for users
# Each credential represents a connected TMS integration (e.g., Dotloop, SkySlope)
class RolloutCredential < ApplicationRecord
  belongs_to :user
  has_many :transaction_tms_syncs, dependent: :destroy

  validates :user_id, presence: true
  validates :credential_id, presence: true, uniqueness: { scope: :user_id }
  validates :app_key, presence: true

  # App keys for supported integrations
  DOTLOOP = "dotloop"
  DOTLOOP_LEGACY = "dotloop-legacy"
  SKYSLOPE = "skyslope"

  TMS_INTEGRATIONS = [ DOTLOOP, DOTLOOP_LEGACY, SKYSLOPE ].freeze
  SUPPORTED_INTEGRATIONS = TMS_INTEGRATIONS.freeze

  scope :for_integration, ->(app_key) { where(app_key: app_key) }
  scope :dotloop, -> { for_integration(DOTLOOP) }
  scope :dotloop_legacy, -> { for_integration(DOTLOOP_LEGACY) }
  scope :skyslope, -> { for_integration(SKYSLOPE) }
  scope :tms_integrations, -> { where(app_key: TMS_INTEGRATIONS) }

  # Returns true if this credential is for a TMS integration
  def tms_integration?
    TMS_INTEGRATIONS.include?(app_key)
  end
end
