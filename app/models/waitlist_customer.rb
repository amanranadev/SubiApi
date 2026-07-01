class WaitlistCustomer < ApplicationRecord
  PREMIUM_MONTHLY = "PREMIUM_MONTHLY".freeze
  PREMIUM_YEARLY = "PREMIUM_YEARLY".freeze
  VALID_PLANS = [ PREMIUM_MONTHLY, PREMIUM_YEARLY ].freeze

  belongs_to :user, optional: true

  validates :name, presence: true
  validates :email, presence: true,
                    uniqueness: { case_sensitive: false, message: "has already been registered for the waitlist" },
                    format: { with: URI::MailTo::EMAIL_REGEXP, message: "is not a valid email address" }
  validates :phone_number, presence: true
  validates :address, presence: true
  validates :city, presence: true
  validates :state, presence: true
  validates :postal_code, presence: true
  validates :selected_plan, presence: true, inclusion: { in: VALID_PLANS, message: "must be PREMIUM_MONTHLY or PREMIUM_YEARLY" }

  before_save :normalize_email

  scope :not_converted, -> { where(converted_to_user: false) }
  scope :converted, -> { where(converted_to_user: true) }
  scope :with_payment_method, -> { where.not(stripe_payment_method_id: nil) }

  def mark_as_converted!(user)
    update!(
      converted_to_user: true,
      converted_at: Time.current,
      user: user
    )
  end

  def has_payment_method?
    stripe_payment_method_id.present?
  end

  private

  def normalize_email
    self.email = email.downcase.strip if email.present?
  end
end
