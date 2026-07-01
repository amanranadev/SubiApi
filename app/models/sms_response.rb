class SmsResponse < ApplicationRecord
  belongs_to :user

  validates :message_sid, presence: true, uniqueness: true
  validates :from_phone, presence: true
  validates :to_phone, presence: true
  validates :message_body, presence: true
  validates :received_at, presence: true

  scope :recent, -> { order(received_at: :desc) }
  scope :by_user, ->(user) { where(user: user) }
  scope :with_media, -> { where.not(media_urls: []) }

  validates :from_phone, format: { with: /\A\+\d{10,15}\z/, message: "must be a valid phone number" }
  validates :to_phone, format: { with: /\A\+\d{10,15}\z/, message: "must be a valid phone number" }

  def has_media?
    media_urls.present? && media_urls.any?
  end

  def media_count
    media_urls&.length || 0
  end

  def formatted_received_at
    received_at.strftime("%Y-%m-%d %H:%M:%S")
  end

  def short_message_body
    message_body.length > 100 ? "#{message_body[0..97]}..." : message_body
  end
end
