class MessageDraft < ApplicationRecord
  belongs_to :user
  belongs_to :contact, optional: true
  belongs_to :related_transaction, class_name: "Transaction", foreign_key: "transaction_id", optional: true

  enum :status, { pending: "pending", sent: "sent", cancelled: "cancelled" }

  validates :recipient_name, presence: true
  validates :message_type, presence: true, inclusion: { in: %w[email sms] }
  validates :body, presence: true
  validates :recipient_email, presence: true, if: -> { message_type == "email" }
  validates :recipient_phone, presence: true, if: -> { message_type == "sms" }

  before_create :set_expires_at

  scope :active, -> { where(status: :pending).where("expires_at > ?", Time.current) }
  scope :expired, -> { where("expires_at <= ?", Time.current) }

  def expired?
    expires_at.present? && expires_at <= Time.current
  end

  def can_send?
    pending? && !expired?
  end

  private

  def set_expires_at
    self.expires_at ||= 24.hours.from_now
  end
end
