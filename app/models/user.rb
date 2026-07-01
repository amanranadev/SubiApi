require "devise"
require "devise/jwt"

class User < ApplicationRecord
  # Include default devise modules. Others available are:
  # :confirmable, :lockable, :timeoutable, :trackable and :omniauthable
  devise :database_authenticatable, :registerable,
         :recoverable, :rememberable, :trackable, :validatable,
         :jwt_authenticatable, :omniauthable,
         jwt_revocation_strategy: JwtDenylist,
         omniauth_providers: [ :google_oauth2, :microsoft_graph ]

  has_one_attached :avatar

  belongs_to :subscription_plan, optional: true
  has_many :team_users, dependent: :destroy
  has_many :team_invitations, dependent: :destroy
  has_many :teams, through: :team_users
  has_many :transactions, dependent: :destroy
  has_many :user_emails, dependent: :destroy
  has_many :user_uploads, dependent: :destroy
  has_many :user_phone_numbers, dependent: :destroy
  has_many :connected_accounts, dependent: :destroy
  has_many :clients, dependent: :destroy
  has_many :user_chats, dependent: :destroy
  has_many :contacts, dependent: :destroy
  has_many :message_drafts, dependent: :destroy
  has_many :user_notification_preference_v2s, dependent: :destroy
  has_many :rollout_credentials, dependent: :destroy
  has_many :cadet_templates, dependent: :destroy
  has_one :agent, dependent: :destroy
  has_one :transaction_coordinator, dependent: :destroy

  def notification_preferences
    @notification_preferences ||= UserNotificationPreferenceService.new(self)
  end


  # User type enum: 0 = agent (solo), 1 = transaction_coordinator (tc), 2 = both
  enum :user_type, { agent: 0, transaction_coordinator: 1, both: 2 }

  validates :email, presence: true, uniqueness: true
  validates :user_type, presence: true
  validates :website, format: { with: URI.regexp(%w[http https]), message: "must be a valid URL" }, allow_blank: true

  before_create :ensure_ical_token
  after_create :send_welcome_email

  # Generate JWT token with the same payload structure as before, but add jti claim
  def generate_jwt
    jti_claim = SecureRandom.uuid
    payload = {
      sub: id.to_s,
      email: email,
      exp: 24.hours.from_now.to_i,
      jti: jti_claim
    }
    JWT.encode(payload, JWT::Secret.key)
  end

  # Keep the from_token method for backward compatibility
  def self.from_token(token)
    begin
      decoded = JWT.decode(token, JWT::Secret.key)[0]
      User.find(decoded["sub"])
    rescue JWT::DecodeError, ActiveRecord::RecordNotFound
      nil
    end
  end

  # Get the picture from avatar attachment, connected account, or user's picture field
  def picture
    # First priority: uploaded avatar
    return avatar_url if avatar.attached?

    # Second priority: OAuth profile image from connected account
    latest_account = connected_accounts.order(updated_at: :desc).first
    return latest_account.picture if latest_account&.picture.present?

    # Fall back to the user's picture field (for backward compatibility)
    self[:picture]
  end

  # Check if the user has a connected account with a specific provider
  def connected_with?(provider)
    connected_accounts.exists?(provider: provider)
  end

  # Get all OAuth providers that the user has connected with
  def connected_providers
    connected_accounts.pluck(:provider).uniq
  end

  # Check if the user has a Stripe customer
  def has_stripe_customer?
    stripe_customer_id.present?
  end

  # Get Stripe customer details
  def stripe_customer
    return nil unless has_stripe_customer?

    begin
      Stripe::Customer.retrieve(stripe_customer_id)
    rescue Stripe::StripeError => e
      Rails.logger.error "Failed to retrieve Stripe customer: #{e.message}"
      nil
    end
  end

  # Method to handle OAuth authentication
  def self.from_omniauth(auth, current_user = nil)
    # First try to find a connected account by provider and uid
    connected_account = ConnectedAccount.where(provider: auth.provider, uid: auth.uid).first

    if connected_account
      # Return the user associated with the connected account
      user = connected_account.user

      # Update the connected account with the latest data, preserving existing refresh token if new one is nil
      existing_refresh_token = connected_account.auth_data&.dig("refresh_token")
      new_refresh_token = auth.credentials.refresh_token || existing_refresh_token

      updated_auth_data = (connected_account.auth_data || {}).merge({
        "name" => auth.info.name,
        "last_name" => auth.info.last_name || auth.info.name.split(" ").last,
        "nickname" => auth.info.nickname || auth.info.name.split(" ").first,
        "email" => auth.info.email,
        "token" => auth.credentials.token,
        "refresh_token" => new_refresh_token,
        "expires_at" => auth.credentials.expires_at ? (auth.credentials.expires_at * 1000) : nil
      })

      connected_account.update(
        picture: auth.info.image,
        auth_data: updated_auth_data
      )

      return user
    elsif current_user
      # If a user is logged in, add the new Google account to their connected accounts
      # regardless of email matching
      ConnectedAccount.find_or_create_from_auth(auth, current_user)
      return current_user
    else
      # If not found and no current user, try to find a user by email
      existing_user = find_by(email: auth.info.email)

      if existing_user
        # Create a connected account for the existing user
        ConnectedAccount.find_or_create_from_auth(auth, existing_user)
        return existing_user
      else
        # Create a new user
        user = create do |u|
          u.email = auth.info.email
          u.password = Devise.friendly_token[0, 20]
          u.name = auth.info.name
          u.last_name = auth.info.last_name || auth.info.name.split(" ").last
          u.nickname = auth.info.nickname || auth.info.name.split(" ").first
          u.picture = auth.info.image

          # Set default subscription plan if needed
          if u.subscription_plan_id.nil?
            default_plan = SubscriptionPlan.find_by(name: "Free") || SubscriptionPlan.first
            u.subscription_plan_id = default_plan.id if default_plan
          end

          # Skip validations that might fail during OAuth signup
          u.onboarding_completed = false
          u.started_onboarding = true
        end

        # Create a connected account for the new user
        ConnectedAccount.find_or_create_from_auth(auth, user)
      end
    end

    user
  end

  def full_name
    if nickname.present?
      "#{nickname} #{last_name}".strip
    else
      "#{name} #{last_name}".strip
    end
  end

  # Generate iCal token
  def generate_ical_token
    SecureRandom.urlsafe_base64(32)
  end

  # Ensure iCal token exists
  def ensure_ical_token
    self.ical_token ||= generate_ical_token
  end

  # Regenerate iCal token (useful for security)
  def regenerate_ical_token!
    update!(ical_token: generate_ical_token)
  end

  # Check if user is a superadmin
  def is_superadmin?
    self[:is_superadmin]
  end

  # Check if user is a transaction coordinator
  def transaction_coordinator?
    user_type == "transaction_coordinator"
  end

  # Check if user is both agent and transaction coordinator
  def both?
    user_type == "both"
  end

  # Check if user is an agent (solo)
  def agent?
    user_type == "agent"
  end

  # Get user type display name
  def user_type_display
    case user_type
    when "transaction_coordinator"
      "Transaction Coordinator"
    when "agent"
      "Agent (Solo)"
    when "both"
      "Both"
    else
      "Unknown"
    end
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

  def send_welcome_email
    CustomDeviseMailer.welcome_email(self).deliver_later
  end
end
