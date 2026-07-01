class Contact < ApplicationRecord
  belongs_to :user

  # Validations
  validates :vendor_type, presence: true
  validates :email, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_blank: true
  validates :website, format: { with: URI.regexp(%w[http https]) }, allow_blank: true
  validates :external_id, uniqueness: { scope: :external_provider }, allow_blank: true
  validates :email, uniqueness: { scope: :user_id }, allow_blank: true

  # Scopes
  scope :favorites, -> { where(is_favorite: true) }
  scope :by_vendor_type, ->(type) { where(vendor_type: type) }
  scope :by_provider, ->(provider) { where(external_provider: provider) }
  scope :ai_categorized, -> { where.not(ai_confidence: nil) }
  scope :high_confidence, -> { where("ai_confidence >= ?", 0.7) }
  scope :search, ->(query) {
    where(
      "individual_name ILIKE :query OR company_name ILIKE :query OR email ILIKE :query OR phone_number ILIKE :query",
      query: "%#{query}%"
    )
  }

  # Enums for external providers
  enum :external_provider, {
    gmail: "gmail",
    outlook: "outlook"
  }, prefix: true

  # Callbacks
  before_validation :normalize_phone_number
  before_validation :normalize_email

  # Instance methods
  def display_name
    individual_name.presence || company_name.presence || "Unnamed Contact"
  end

  def full_name
    [ individual_name, company_name ].compact.join(" - ")
  end

  def is_imported?
    external_id.present? && external_provider.present?
  end

  def provider_display_name
    case external_provider
    when "gmail"
      "Gmail"
    when "outlook"
      "Outlook"
    else
      "Manual"
    end
  end

  def ai_categorized?
    ai_confidence.present?
  end

  def high_confidence_ai?
    ai_confidence.present? && ai_confidence >= 0.7
  end

  def confidence_percentage
    return nil unless ai_confidence.present?
    (ai_confidence * 100).round(1)
  end

  private

  def normalize_phone_number
    return unless phone_number.present?

    # Remove all non-digit characters except + for international numbers
    cleaned = phone_number.gsub(/[^\d+]/, "")

    # Format US numbers if they're 10 digits
    if cleaned.length == 10 && !cleaned.start_with?("+")
      self.phone_number = "(#{cleaned[0..2]}) #{cleaned[3..5]}-#{cleaned[6..9]}"
    else
      self.phone_number = cleaned
    end
  end

  def normalize_email
    return unless email.present?
    self.email = email.strip.downcase
  end
end
