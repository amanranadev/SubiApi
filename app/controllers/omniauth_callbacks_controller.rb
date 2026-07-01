class OmniauthCallbacksController < Devise::OmniauthCallbacksController
  # Skip authentication for OAuth callbacks but add custom authentication
  skip_before_action :authenticate_user, only: [ :google_oauth2, :microsoft_graph, :failure ]

  # Handle Google OAuth callback
  def google_oauth2
    # Get access_token to call Google API
    access_token = request.env["omniauth.auth"]
    log_oauth_request_details("google_oauth2")

    # Extract and validate the JWT token from the state parameter
    current_user = authenticate_from_state_token

    # Find or create user with the OAuth data
    # Pass current_user to from_omniauth to only create connected accounts for logged-in users
    @user = User.from_omniauth(access_token, current_user)

    if @user&.persisted?
      # Check if we need to redirect for consent to get refresh token
      connected_account = @user.connected_accounts.find_by(provider: "google_oauth2", uid: access_token.uid)

      if connected_account&.needs_refresh_token?
        Rails.logger.info "Connected account #{connected_account.id} needs refresh token, redirecting for consent"
        # Store the user token temporarily and redirect for consent
        temp_token = @user.generate_jwt
        state = build_oauth_state(temp_token, @oauth_client_type)
        # Use login_hint to pre-select the account and skip account selection
        user_email = connected_account.auth_data&.dig("email") || @user.email
        consent_url = "/api/auth/google_oauth2?prompt=consent&login_hint=#{CGI.escape(user_email)}&state=#{CGI.escape(state)}"
        redirect_to consent_url, allow_other_host: true
        return
      end

      # Check if calendar access is still valid (handles revoked permissions)
      if connected_account&.needs_calendar_consent?
        Rails.logger.info "Connected account #{connected_account.id} needs calendar consent, redirecting for consent"
        # Store the user token temporarily and redirect for consent
        temp_token = @user.generate_jwt
        state = build_oauth_state(temp_token, @oauth_client_type)
        # Use login_hint to pre-select the account and skip account selection
        user_email = connected_account.auth_data&.dig("email") || @user.email
        consent_url = "/api/auth/google_oauth2?prompt=consent&login_hint=#{CGI.escape(user_email)}&state=#{CGI.escape(state)}"
        redirect_to consent_url, allow_other_host: true
        return
      end

      # Generate JWT token
      token = @user.generate_jwt

      # Create a team for new users if needed
      if @user.teams.empty?
        @user.teams << Team.create
        @user.team_users.first&.update(role: :owner)
      end

      # Redirect to frontend with token
      callback_url = build_callback_url(token, @oauth_client_type)
      Rails.logger.info "OAuth success - Redirecting to: #{callback_url}"
      redirect_to callback_url, allow_other_host: true
    else
      # If user creation/connection failed, redirect to login page with error
      error_message = current_user ? "account_connection_failed" : "authentication_required"
      redirect_to "#{web_frontend_url}/login?error=#{error_message}", allow_other_host: true
    end
  end

  # Handle Microsoft OAuth callback
  def microsoft_graph
    # Get access_token to call Microsoft API
    access_token = request.env["omniauth.auth"]
    log_oauth_request_details("microsoft_graph")

    # Extract and validate the JWT token from the state parameter
    current_user = authenticate_from_state_token

    # Find or create user with the OAuth data
    # Pass current_user to from_omniauth to only create connected accounts for logged-in users
    @user = User.from_omniauth(access_token, current_user)

    if @user&.persisted?
      # Check if we need to redirect for consent to get refresh token
      connected_account = @user.connected_accounts.find_by(provider: "microsoft_graph", uid: access_token.uid)

      if connected_account&.needs_refresh_token?
        Rails.logger.info "Connected account #{connected_account.id} needs refresh token, redirecting for consent"
        # Store the user token temporarily and redirect for consent
        temp_token = @user.generate_jwt
        state = build_oauth_state(temp_token, @oauth_client_type)
        # Use login_hint to pre-select the account and skip account selection
        user_email = connected_account.auth_data&.dig("email") || @user.email
        consent_url = "/api/auth/microsoft_graph?prompt=consent&login_hint=#{CGI.escape(user_email)}&state=#{CGI.escape(state)}"
        redirect_to consent_url, allow_other_host: true
        return
      end

      # Check if calendar access is still valid (handles revoked permissions)
      if connected_account&.needs_calendar_consent?
        Rails.logger.info "Connected account #{connected_account.id} needs calendar consent, redirecting for consent"
        # Store the user token temporarily and redirect for consent
        temp_token = @user.generate_jwt
        state = build_oauth_state(temp_token, @oauth_client_type)
        # Use login_hint to pre-select the account and skip account selection
        user_email = connected_account.auth_data&.dig("email") || @user.email
        consent_url = "/api/auth/microsoft_graph?prompt=consent&login_hint=#{CGI.escape(user_email)}&state=#{CGI.escape(state)}"
        redirect_to consent_url, allow_other_host: true
        return
      end

      # Generate JWT token
      token = @user.generate_jwt

      # Create a team for new users if needed
      if @user.teams.empty?
        @user.teams << Team.create
        @user.team_users.first&.update(role: :owner)
      end

      # Redirect to frontend with token
      callback_url = build_callback_url(token, @oauth_client_type)
      Rails.logger.info "OAuth success - Redirecting to: #{callback_url}"
      redirect_to callback_url, allow_other_host: true
    else
      # If user creation/connection failed, redirect to login page with error
      error_message = current_user ? "account_connection_failed" : "authentication_required"
      redirect_to "#{web_frontend_url}/login?error=#{error_message}", allow_other_host: true
    end
  end

  # Handle OAuth failure
  def failure
    redirect_to "#{web_frontend_url}/login?error=#{params[:message]}", allow_other_host: true
  end

  private

  # Build callback URL handling mobile vs web clients.
  # This avoids redirecting mobile OAuth callbacks to web onboarding/login pages.
  def build_callback_url(token, client_type = nil)
    frontend_url = resolve_frontend_url(client_type)

    # Detect deeplink format: scheme://host (no path, not http/https)
    is_deeplink = frontend_url.match?(/^[^:]+:\/\/[^\/]+$/) && !frontend_url.match?(/^https?:\/\//)

    if is_deeplink
      # Deeplink: oksubi://auth -> oksubi://auth/callback?token=...
      callback_url = "#{frontend_url}/callback?token=#{CGI.escape(token)}"
      Rails.logger.debug "Deep link detected - Generated callback URL: #{callback_url}"
      callback_url
    else
      # Web URL: https://staging.oksubi.com -> https://staging.oksubi.com/auth/callback?token=...
      "#{frontend_url}/auth/callback?token=#{CGI.escape(token)}"
    end
  end

  def authenticate_from_state_token
    state_data = parse_oauth_state(params[:state])
    token = state_data[:token]
    @oauth_client_type = state_data[:client_type]

    return nil unless token

    begin
      decoded = JWT.decode(token, JWT::Secret.key)[0]
      jti = decoded["jti"]

      return nil if jti && JwtDenylist.exists?(jti: jti)

      User.from_token(token)
    rescue JWT::DecodeError => e
      Rails.logger.warn "Invalid token in OAuth state: #{e.message}"
      nil
    end
  end

  # Parse OAuth state while supporting legacy plain-JWT state values.
  # New format is Base64-encoded JSON: { token: "...", client: "web|mobile" }
  def parse_oauth_state(raw_state)
    return { token: nil, client_type: oauth_client_hint } if raw_state.blank?

    # Legacy format: plain JWT in state
    if raw_state.include?(".")
      return { token: raw_state, client_type: oauth_client_hint }
    end

    begin
      padded_state = raw_state.to_s
      padding = "=" * ((4 - padded_state.length % 4) % 4)
      decoded = Base64.urlsafe_decode64("#{padded_state}#{padding}")
      payload = JSON.parse(decoded)
      client_type = payload["client"].to_s.downcase.presence || oauth_client_hint
      { token: payload["token"], client_type: client_type }
    rescue JSON::ParserError, ArgumentError => e
      Rails.logger.warn "Invalid OAuth state payload: #{e.message}"
      { token: nil, client_type: oauth_client_hint }
    end
  end

  def build_oauth_state(token, client_type = nil)
    payload = {
      token: token,
      client: client_type.presence
    }
    Base64.urlsafe_encode64(payload.to_json, padding: false)
  end

  def resolve_frontend_url(client_type = nil)
    normalized_client = client_type.to_s.downcase
    web_url = web_frontend_url
    mobile_url = ENV["FRONTEND_MOBILE_URL"].presence

    if normalized_client == "mobile"
      if mobile_url.present?
        mobile_url
      else
        Rails.logger.warn "FRONTEND_MOBILE_URL not set, falling back to web FRONTEND_URL for mobile OAuth redirect"
        web_url
      end
    else
      web_url
    end
  end

  def web_frontend_url
    ENV["FRONTEND_WEB_URL"].presence || ENV["FRONTEND_URL"].presence || "http://localhost:3000"
  end

  def oauth_client_hint
    # OmniAuth preserves original request params in request.env["omniauth.params"].
    # This lets us keep client=mobile across callback and consent loops.
    env_client = request.env["omniauth.params"].is_a?(Hash) ? request.env["omniauth.params"]["client"] : nil
    params[:client].to_s.downcase.presence || env_client.to_s.downcase.presence
  end

  def log_oauth_request_details(provider)
    strategy = request.env["omniauth.strategy"]
    redirect_uri = strategy&.callback_url
    request_phase_url = "#{request.base_url}/api/auth/#{provider}"

    Rails.logger.info "OAuth request phase URL (#{provider}): #{request_phase_url}"
    Rails.logger.info "OAuth redirect_uri/callback_url (#{provider}): #{redirect_uri}" if redirect_uri.present?
  rescue => e
    Rails.logger.warn "Failed to log OAuth request details for #{provider}: #{e.message}"
  end
end
