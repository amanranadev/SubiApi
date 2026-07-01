class AuthController < ApplicationController
  skip_before_action :authenticate_user, only: [ :login, :signup, :logout, :oauth_providers, :google_token ]

  # Google Client IDs for token verification (from credentials or ENV)
  GOOGLE_CLIENT_IDS = [
    Rails.application.credentials.dig(:google, :client_id),
    Rails.application.credentials.dig(:google, :ios_client_id),
    Rails.application.credentials.dig(:google, :android_client_id),
    ENV["GOOGLE_CLIENT_ID"]
  ].compact

  # POST /auth/login
  def login
    auth_params = params[:auth] || params
    user = User.find_by(email: auth_params[:email])

    if user&.valid_password?(auth_params[:password])
      # Use Devise's JWT token generation
      sign_in(user)
      @token = user.generate_jwt
      @user = user
      @teams_hash = user.teams.map { |team| { id: team.id, name: team.name, logo: team.logo_url } }
      @message = "Include this token in the Authorization header as 'Bearer [token]' for all subsequent requests."
      render :login, formats: :json
    else
      render json: { error: "Invalid email or password" }, status: :unauthorized
    end
  end

  # POST /auth/signup
  def signup
    auth_params = params[:auth] || params
    user = User.new(
      email: auth_params[:email],
      password: auth_params[:password],
      password_confirmation: auth_params[:password],
      name: auth_params[:name] || "",
      last_name: auth_params[:lastName] || "",
      nickname: auth_params[:nickname] || "",
      picture: auth_params[:picture] || "",
      subscription_plan: SubscriptionPlan.free
    )

    if user.save
      begin
        stripe_service = StripeService.new
        stripe_service.create_customer(user)
      rescue Stripe::StripeError => e
        Rails.logger.error "Failed to create Stripe customer for user #{user.id}: #{e.message}"
      end

      sign_in(user)
      @token = user.generate_jwt

      # Only create a team if there's no invitation_id
      unless params[:invitation_id].present?
        user.teams << Team.create
        user.team_users.first.update(role: :owner)
      end

      @user = user
      @teams_hash = user.teams.map { |team| { id: team.id, name: team.name, logo: team.logo_url } }
      render :signup, formats: :json, status: :created
    else
      render json: { errors: user.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # GET /auth/profile
  def profile
    @user = current_user
    @teams_hash = current_user.teams.map { |team| { id: team.id, name: team.name, logo: team.logo_url } }
    render :profile, formats: :json
  end

  # DELETE /auth/logout
  def logout
    # For testing purposes, we'll just return a success message
    # In a real application, we would revoke the token based on the token in the Authorization header

    # Check if we have a token parameter (for testing)
    if params[:token].present?
      # For testing purposes, we'll just return a success message
      @message = "Logged out successfully"
      render :logout, formats: :json
    else
      # Check if we have an Authorization header
      header = request.headers["Authorization"]
      if header.present?
        # For testing purposes, we'll just return a success message
        @message = "Logged out successfully"
        render :logout, formats: :json
      else
        # No token provided
        render json: { error: "No token provided" }, status: :unprocessable_entity
      end
    end
  end

  # GET /auth/oauth_providers
  def oauth_providers
    # Get the list of available OAuth providers
    @available_providers = [
      {
        name: "google_oauth2",
        display_name: "Google",
        auth_url: user_google_oauth2_omniauth_authorize_path
      }
    ]

    # If user is logged in, include information about which providers they've connected with
    if current_user
      connected_providers = current_user.connected_providers

      @available_providers.each do |provider|
        provider[:connected] = connected_providers.include?(provider[:name])
      end
    end

    render :oauth_providers, formats: :json
  end

  # GET /auth/ical_url
  def ical_url
    # Ensure the user has an iCal token
    current_user.ensure_ical_token
    current_user.save! if current_user.ical_token_changed?

    @ical_url = ical_feed_url(token: current_user.ical_token, host: request.base_url)
    render :ical_url, formats: :json
  end

  # POST /auth/google
  # Accepts a Google ID token from mobile app and returns a backend JWT
  def google_token
    id_token = params[:id_token]

    if id_token.blank?
      render json: { error: "id_token is required" }, status: :bad_request
      return
    end

    Rails.logger.info "=== Google Token Auth Started ==="

    # Verify the Google ID token
    google_payload = verify_google_id_token(id_token)

    if google_payload.nil?
      Rails.logger.error "Google token verification failed"
      render json: { error: "Invalid Google token" }, status: :unauthorized
      return
    end

    Rails.logger.info "Google token verified for email: #{google_payload['email']}"

    # Build OmniAuth-style auth hash from Google payload
    auth = build_omniauth_hash_from_google(google_payload)

    # Use existing User.from_omniauth method
    @user = User.from_omniauth(auth)

    if @user.nil? || !@user.persisted?
      Rails.logger.error "Failed to find or create user from Google data"
      render json: { error: "Failed to create user account" }, status: :unprocessable_entity
      return
    end

    # Ensure user has a subscription plan
    if @user.subscription_plan.nil?
      @user.subscription_plan = SubscriptionPlan.find_by(name: "Free") || SubscriptionPlan.first
      @user.save if @user.subscription_plan
    end

    # Ensure user has a team (same as OmniauthCallbacksController)
    if @user.teams.empty?
      @user.teams << Team.create
      @user.team_users.first&.update(role: :owner)
    end

    # Create Stripe customer if not exists
    if @user.stripe_customer_id.blank?
      begin
        stripe_service = StripeService.new
        stripe_service.create_customer(@user)
      rescue Stripe::StripeError => e
        Rails.logger.error "Failed to create Stripe customer for user #{@user.id}: #{e.message}"
      end
    end

    # Sign in and generate JWT
    sign_in(@user)
    @token = @user.generate_jwt
    @teams_hash = @user.teams.map { |team| { id: team.id, name: team.name, logo: team.logo_url } }
    @message = "Successfully authenticated with Google"

    Rails.logger.info "=== Google Token Auth Success - User: #{@user.id} ==="

    render :login, formats: :json
  end

  private

  def verify_google_id_token(id_token)
    # Use Google's tokeninfo endpoint to verify the token
    response = HTTParty.get(
      "https://oauth2.googleapis.com/tokeninfo",
      query: { id_token: id_token },
      timeout: 10
    )

    if response.success?
      payload = response.parsed_response

      # Verify the audience (client ID)
      unless GOOGLE_CLIENT_IDS.include?(payload["aud"])
        Rails.logger.error "Google token audience mismatch: #{payload['aud']}"
        return nil
      end

      # Verify the token is not expired
      if payload["exp"].to_i < Time.current.to_i
        Rails.logger.error "Google token expired"
        return nil
      end

      # Verify email is verified
      unless payload["email_verified"] == "true" || payload["email_verified"] == true
        Rails.logger.error "Google email not verified"
        return nil
      end

      payload
    else
      Rails.logger.error "Google tokeninfo request failed: #{response.code} - #{response.body}"
      nil
    end
  rescue HTTParty::Error, Timeout::Error => e
    Rails.logger.error "Google token verification error: #{e.message}"
    nil
  end

  # Build an OmniAuth-style hash from Google ID token payload
  # This allows us to reuse User.from_omniauth
  def build_omniauth_hash_from_google(google_payload)
    OmniAuth::AuthHash.new(
      provider: "google_oauth2",
      uid: google_payload["sub"],
      info: OmniAuth::AuthHash::InfoHash.new(
        email: google_payload["email"],
        name: google_payload["name"] || "#{google_payload['given_name']} #{google_payload['family_name']}".strip,
        first_name: google_payload["given_name"],
        last_name: google_payload["family_name"],
        image: google_payload["picture"],
        nickname: google_payload["given_name"]
      ),
      credentials: OmniAuth::AuthHash.new(
        token: nil,  # ID token flow doesn't provide access token
        refresh_token: nil,
        expires_at: nil
      )
    )
  end
end
