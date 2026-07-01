# frozen_string_literal: true

# Tracks sync status between a Transaction and a TMS (via RolloutCredential).
# Each record represents a sync relationship - one transaction can sync to multiple TMS systems.
#
# Status flow:
#   pending  -> synced (success) or failed (error)
#   synced   -> pending (on transaction update)
#   failed   -> pending (on retry) or synced (success)
#   *        -> deleted (when transaction is deleted from TMS)
#
class TransactionTmsSync < ApplicationRecord
  # Statuses
  STATUS_PENDING = "pending"
  STATUS_SYNCED = "synced"
  STATUS_FAILED = "failed"
  STATUS_DELETED = "deleted"

  STATUSES = [ STATUS_PENDING, STATUS_SYNCED, STATUS_FAILED, STATUS_DELETED ].freeze

  belongs_to :synced_transaction, class_name: "Transaction", foreign_key: "transaction_id"
  belongs_to :rollout_credential

  validates :status, presence: true, inclusion: { in: STATUSES }
  validates :transaction_id, uniqueness: { scope: :rollout_credential_id }

  # Alias for more natural access
  alias_method :tms_transaction, :synced_transaction

  # Scopes for querying sync status
  scope :pending, -> { where(status: STATUS_PENDING) }
  scope :synced, -> { where(status: STATUS_SYNCED) }
  scope :failed, -> { where(status: STATUS_FAILED) }
  scope :deleted, -> { where(status: STATUS_DELETED) }
  scope :needs_sync, -> { where(status: [ STATUS_PENDING, STATUS_FAILED ]) }

  # Mark as successfully synced
  def mark_synced!(external_id)
    update!(
      status: STATUS_SYNCED,
      external_id: external_id,
      last_synced_at: Time.current,
      last_error: nil,
      error_count: 0
    )
  end

  # Mark as failed with error details
  def mark_failed!(error_message)
    update!(
      status: STATUS_FAILED,
      last_error: error_message.to_s.truncate(1000),
      error_count: error_count + 1,
      last_error_at: Time.current
    )
  end

  # Mark as pending (for retry or after transaction update)
  def mark_pending!
    update!(status: STATUS_PENDING)
  end

  # Mark as deleted (after successful TMS deletion)
  def mark_deleted!
    update!(status: STATUS_DELETED, last_synced_at: Time.current)
  end

  # Check if this sync should be retried based on error count
  # After 5 consecutive failures, we stop retrying
  def should_retry?
    error_count < 5
  end
end
