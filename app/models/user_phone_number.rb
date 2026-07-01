class UserPhoneNumber < ApplicationRecord
  belongs_to :user

  validates :phone_number, presence: true, uniqueness: { scope: :user_id, case_sensitive: false }
  validates :phone_number, format: { with: /\A\d{10}\z/, message: "must be exactly 10 digits" }

  before_validation :normalize_phone_number

  private

  # Normalize phone number to 10-digit format (xxxxxxxxxx)
  # Removes all formatting, country codes, and + signs
  def normalize_phone_number
    return unless phone_number.present?

    # Remove all non-digit characters
    cleaned = phone_number.to_s.gsub(/\D/, "")

    # Remove country code if present (US: 1 at the start, or +1)
    if cleaned.length == 11 && cleaned.start_with?("1")
      # US number with country code: 1xxxxxxxxxx -> xxxxxxxxxx
      cleaned = cleaned[1..-1]
    elsif cleaned.length > 10
      # If longer than 10, try to extract last 10 digits (handles +1 prefix)
      cleaned = cleaned[-10..-1] if cleaned.length >= 10
    end

    # Validate we have exactly 10 digits
    if cleaned.length == 10 && cleaned.match?(/\A\d{10}\z/)
      self.phone_number = cleaned
    else
      # If we can't normalize to 10 digits, keep original for validation error
      Rails.logger.warn "Unable to normalize phone number to 10 digits: #{phone_number.inspect} (cleaned: #{cleaned}, length: #{cleaned.length})"
    end
  end
end
