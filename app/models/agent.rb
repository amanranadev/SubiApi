class Agent < ApplicationRecord
  belongs_to :user
  has_one_attached :avatar

  # Validations
  validates :agent_name, presence: true
  validates :phone, presence: true
  validates :email, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :license, presence: true
  validates :website, format: { with: URI.regexp(%w[http https]) }, allow_blank: true
  validates :email, uniqueness: { scope: :user_id }

  # Callbacks
  before_validation :normalize_phone_number
  before_validation :normalize_email

  # Scopes
  scope :by_user, ->(user) { where(user: user) }
  scope :search, ->(query) {
    where(
      "agent_name ILIKE :query OR brokerage_name ILIKE :query OR email ILIKE :query OR phone ILIKE :query",
      query: "%#{query}%"
    )
  }

  # Instance methods
  def display_name
    agent_name.presence || "Unnamed Agent"
  end

  def full_display_name
    [ agent_name, brokerage_name ].compact.join(" - ")
  end

  def has_team?
    name_of_team.present?
  end

  def has_managing_broker?
    managing_broker_name.present?
  end

  def avatar_url(expires_in: 1.hour)
    return nil unless avatar.attached?

    if avatar.blob.service.class.name == "ActiveStorage::Service::S3Service"
      avatar.blob.service.url(
        avatar.blob.key,
        expires_in: expires_in,
        filename: avatar.filename,
        disposition: "inline",
        content_type: avatar.content_type
      )
    else
      Rails.application.routes.url_helpers.rails_blob_url(avatar, only_path: false, host: ENV["BACKEND_URL"])
    end
  end

  private

  def normalize_phone_number
    return unless phone.present?

    # Remove all non-digit characters except + for international numbers
    cleaned = phone.gsub(/[^\d+]/, "")

    # Format US numbers if they're 10 digits
    if cleaned.length == 10 && !cleaned.start_with?("+")
      self.phone = "(#{cleaned[0..2]}) #{cleaned[3..5]}-#{cleaned[6..9]}"
    else
      self.phone = cleaned
    end
  end

  def normalize_email
    return unless email.present?
    self.email = email.strip.downcase
  end
end
