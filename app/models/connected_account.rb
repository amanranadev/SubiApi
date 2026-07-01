require "httparty"

class ConnectedAccount < ApplicationRecord
  belongs_to :user
  has_many :connected_account_calendar_events, dependent: :destroy

  # Encrypt the auth_data field which contains sensitive OAuth tokens
  encrypts :auth_data

  validates :provider, presence: true
  validates :uid, presence: true
  validates :provider, uniqueness: { scope: :uid }

  # Check if the token is expired or will expire soon (within the next hour)
  def token_expired_or_expiring_soon?
    return true unless auth_data && auth_data["expires_at"] && auth_data["token"]

    # Convert expires_at from milliseconds to seconds and compare with current time
    expiration_time = Time.at(auth_data["expires_at"] / 1000)
    expiration_time < Time.now + 1.hour
  end

  # Refresh the token if it's expired or about to expire
  def refresh_token_if_needed
    return unless [ "google_oauth2", "microsoft_graph" ].include?(provider)
    return unless auth_data && auth_data["refresh_token"]
    return unless token_expired_or_expiring_soon?

    Rails.logger.info "Refreshing token for connected account #{id}"

    case provider
    when "google_oauth2"
      refresh_google_token
    when "microsoft_graph"
      refresh_microsoft_token
    else
      false
    end
  end

  # Get a valid access token, refreshing if necessary
  def valid_access_token
    refresh_token_if_needed if token_expired_or_expiring_soon?
    auth_data["token"]
  end

  # Find or create a connected account from OAuth data
  def self.find_or_create_from_auth(auth, user)
    connected_account = find_or_initialize_by(
      provider: auth.provider,
      uid: auth.uid
    )

    # Preserve existing refresh_token if no new one is provided
    existing_refresh_token = connected_account.persisted? ? connected_account.auth_data&.dig("refresh_token") : nil
    new_refresh_token = auth.credentials.refresh_token || existing_refresh_token

    # Store the OAuth tokens and user info
    auth_data = {
      "name" => auth.info.name,
      "last_name" => auth.info.last_name || auth.info.name.split(" ").last,
      "nickname" => auth.info.nickname || auth.info.name.split(" ").first,
      "email" => auth.info.email,
      "token" => auth.credentials.token,
      "refresh_token" => new_refresh_token,
      "expires_at" => auth.credentials.expires_at ? (auth.credentials.expires_at * 1000) : nil # Convert to milliseconds
    }

    # Track if this account needs a refresh token
    needs_refresh_token = new_refresh_token.blank?

    connected_account.assign_attributes(
      user: user,
      picture: auth.info.image,
      auth_data: auth_data
    )

    connected_account.save!

    # Store flag for controller to handle consent redirect if needed
    connected_account.instance_variable_set(:@needs_refresh_token, needs_refresh_token)

    connected_account
  end

  # Create Apple calendar connected account with app-specific password
  def self.create_apple_calendar_account(user, username, app_password, name = nil)
    connected_account = find_or_initialize_by(
      provider: "apple_calendar",
      uid: username
    )

    # Store the Apple credentials (app-specific password will be encrypted)
    auth_data = {
      "username" => username,
      "app_password" => app_password,
      "name" => name || username.split("@").first.capitalize
    }

    connected_account.assign_attributes(
      user: user,
      auth_data: auth_data
    )

    connected_account.save!
    connected_account
  end

  # Check if this account needs a refresh token
  def needs_refresh_token?
    # Apple Calendar doesn't use refresh tokens
    return false if provider == "apple_calendar"
    auth_data&.dig("refresh_token").blank?
  end

  # Check if the account has valid access to a specific scope
  # This actually tests the token by making a minimal API call
  def has_valid_scope_access?(scope)
    case provider
    when "google_oauth2"
      check_google_scope_access(scope)
    when "microsoft_graph"
      check_microsoft_scope_access(scope)
    when "apple_calendar"
      check_apple_scope_access(scope)
    else
      # For other providers, assume valid if we have a token
      auth_data&.dig("token").present?
    end
  end

  # Check if the account needs to re-authenticate for calendar access
  def needs_calendar_consent?
    # Apple Calendar doesn't use refresh tokens - check differently
    return !has_valid_apple_credentials? if provider == "apple_calendar"
    return true if needs_refresh_token?

    # Even with a refresh token, access might have been revoked
    !has_valid_scope_access?("calendar")
  end

  # Check if Apple credentials are valid (username and app-specific password)
  def has_valid_apple_credentials?
    return false unless provider == "apple_calendar"
    return false unless auth_data&.dig("username").present?
    return false unless auth_data&.dig("app_password").present?

    true
  end

  private

  def refresh_google_token
    # Validate required environment variables
    unless ENV["GOOGLE_CLIENT_ID"].present? && ENV["GOOGLE_CLIENT_SECRET"].present?
      Rails.logger.error "Missing required environment variables: GOOGLE_CLIENT_ID or GOOGLE_CLIENT_SECRET"
      return false
    end

    # Validate refresh token
    unless auth_data["refresh_token"].present?
      Rails.logger.error "Missing refresh_token in auth_data for connected account #{id}"
      return false
    end

    begin
      # Use HTTParty or Net::HTTP to make the refresh request directly
      # This avoids issues with the Google Auth gem's automatic refresh

      # Build the form data manually to ensure proper encoding
      form_data = {
        client_id: ENV["GOOGLE_CLIENT_ID"],
        client_secret: ENV["GOOGLE_CLIENT_SECRET"],
        refresh_token: auth_data["refresh_token"],
        grant_type: "refresh_token"
      }

      # Log the request for debugging (remove sensitive data)
      Rails.logger.debug "Refreshing Google token with form data: #{form_data.except(:client_secret, :refresh_token)}"

      response = HTTParty.post("https://oauth2.googleapis.com/token", {
        body: form_data,
        headers: {
          "Content-Type" => "application/x-www-form-urlencoded"
        }
      })

      if response.success?
        token_data = response.parsed_response

        # Calculate new expiration time
        expires_at = Time.now + token_data["expires_in"].seconds

        # Update the connected account with the new token
        update(
          auth_data: auth_data.merge(
            "token" => token_data["access_token"],
            "expires_at" => (expires_at.to_i * 1000) # Convert to milliseconds
          )
        )

        Rails.logger.info "Successfully refreshed token for connected account #{id}"
        true
      else
        Rails.logger.error "Failed to refresh token for connected account #{id}:"
        Rails.logger.error "Response code: #{response.code}"
        Rails.logger.error "Response headers: #{response.headers}"
        Rails.logger.error "Response body: #{response.body}"
        Rails.logger.error "Request URL: https://oauth2.googleapis.com/token"
        Rails.logger.error "Request body: #{form_data.except(:client_secret, :refresh_token)}"
        false
      end
    rescue => e
      Rails.logger.error "Error refreshing token for connected account #{id}: #{e.message}"
      false
    end
  end

  def refresh_microsoft_token
    # Validate required environment variables
    unless ENV["MICROSOFT_CLIENT_ID"].present? && ENV["MICROSOFT_CLIENT_SECRET"].present?
      Rails.logger.error "Missing required environment variables: MICROSOFT_CLIENT_ID or MICROSOFT_CLIENT_SECRET"
      return false
    end

    # Validate refresh token
    unless auth_data["refresh_token"].present?
      Rails.logger.error "Missing refresh_token in auth_data for connected account #{id}"
      return false
    end

    begin
      # Microsoft uses a different token endpoint
      tenant_id = ENV["MICROSOFT_TENANT_ID"] || "common"

      form_data = {
        client_id: ENV["MICROSOFT_CLIENT_ID"],
        client_secret: ENV["MICROSOFT_CLIENT_SECRET"],
        refresh_token: auth_data["refresh_token"],
        grant_type: "refresh_token",
        scope: "openid email profile offline_access Calendars.ReadWrite"
      }

      # Log the request for debugging (remove sensitive data)
      Rails.logger.debug "Refreshing Microsoft token with form data: #{form_data.except(:client_secret, :refresh_token)}"

      response = HTTParty.post("https://login.microsoftonline.com/#{tenant_id}/oauth2/v2.0/token", {
        body: form_data,
        headers: {
          "Content-Type" => "application/x-www-form-urlencoded"
        }
      })

      if response.success?
        token_data = response.parsed_response

        # Calculate new expiration time
        expires_at = Time.now + token_data["expires_in"].seconds

        # Update the connected account with the new token
        # Microsoft may return a new refresh token
        new_auth_data = auth_data.merge(
          "token" => token_data["access_token"],
          "expires_at" => (expires_at.to_i * 1000) # Convert to milliseconds
        )

        # Update refresh token if a new one was provided
        if token_data["refresh_token"].present?
          new_auth_data["refresh_token"] = token_data["refresh_token"]
        end

        update(auth_data: new_auth_data)

        Rails.logger.info "Successfully refreshed Microsoft token for connected account #{id}"
        true
      else
        Rails.logger.error "Failed to refresh Microsoft token for connected account #{id}:"
        Rails.logger.error "Response code: #{response.code}"
        Rails.logger.error "Response headers: #{response.headers}"
        Rails.logger.error "Response body: #{response.body}"
        Rails.logger.error "Request URL: https://login.microsoftonline.com/#{tenant_id}/oauth2/v2.0/token"
        Rails.logger.error "Request body: #{form_data.except(:client_secret, :refresh_token)}"
        false
      end
    rescue => e
      Rails.logger.error "Error refreshing Microsoft token for connected account #{id}: #{e.message}"
      false
    end
  end

  # Check if Google OAuth token has access to a specific scope
  def check_google_scope_access(scope)
    return false unless auth_data&.dig("token").present?

    begin
      case scope
      when "calendar"
        # Try to list calendars as a minimal API call to test calendar access
        service = GoogleCalendar::GoogleCalendarService.new(self)
        calendars = service.list_calendars

        # If we get nil, it means authorization failed
        # If we get an array (even empty), it means we have access
        calendars != nil
      else
        # For other scopes, just check if we have a valid token
        valid_access_token.present?
      end
    rescue Signet::AuthorizationError, Google::Apis::AuthorizationError => e
      Rails.logger.info "Scope access check failed for #{provider} account #{id}: #{e.message}"
      false
    rescue => e
      Rails.logger.error "Unexpected error checking scope access for #{provider} account #{id}: #{e.message}"
      false
    end
  end

  # Check if Microsoft OAuth token has access to a specific scope
  def check_microsoft_scope_access(scope)
    return false unless auth_data&.dig("token").present?

    begin
      case scope
      when "calendar"
        # Try to list calendars as a minimal API call to test calendar access
        service = MicrosoftCalendar::MicrosoftCalendarService.new(self)
        calendars = service.list_calendars

        # If we get nil, it means authorization failed
        # If we get an array (even empty), it means we have access
        calendars != nil
      else
        # For other scopes, just check if we have a valid token
        valid_access_token.present?
      end
    rescue => e
      # Handle any authorization errors
      if e.message.include?("401") || e.message.include?("Unauthorized")
        Rails.logger.info "Scope access check failed for #{provider} account #{id}: #{e.message}"
        false
      else
        Rails.logger.error "Unexpected error checking scope access for #{provider} account #{id}: #{e.message}"
        false
      end
    end
  end

  # Check if Apple credentials have access to a specific scope
  def check_apple_scope_access(scope)
    return false unless has_valid_apple_credentials?

    begin
      case scope
      when "calendar"
        # Try to list calendars as a minimal API call to test calendar access
        service = AppleCalendar::AppleCalendarService.new(self)
        calendars = service.list_calendars

        # If we get nil, it means authorization failed
        # If we get an array (even empty), it means we have access
        calendars != nil
      else
        # For other scopes, just check if we have valid credentials
        has_valid_apple_credentials?
      end
    rescue => e
      # Handle any CalDAV authorization errors
      if e.message.include?("401") || e.message.include?("Unauthorized") || e.message.include?("Authentication")
        Rails.logger.info "Scope access check failed for #{provider} account #{id}: #{e.message}"
        false
      else
        Rails.logger.error "Unexpected error checking scope access for #{provider} account #{id}: #{e.message}"
        false
      end
    end
  end
end
