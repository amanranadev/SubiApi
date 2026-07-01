class MicrosoftCalendarsController < ApplicationController
  # GET /microsoft_calendars
  # List all Microsoft Calendars for the current user from all connected Microsoft accounts
  def index
    # Find all of the user's Microsoft connected accounts
    connected_accounts = current_user.connected_accounts.where(provider: "microsoft_graph")

    if connected_accounts.empty?
      render json: { error: "No Microsoft accounts connected" }, status: :bad_request
      return
    end

    # Initialize result structure
    result = {
      accounts: []
    }

    # Process each connected account
    connected_accounts.each do |connected_account|
      # Initialize the Microsoft Calendar service
      calendar_service = MicrosoftCalendar::MicrosoftCalendarService.new(connected_account)

      # Get the list of calendars
      calendars = calendar_service.list_calendars

      # Check if authorization failed (nil means auth error, [] means no calendars)
      needs_consent = calendars.nil?

      # Add account info and calendars to the result
      result[:accounts] << {
        id: connected_account.id,
        email: connected_account.auth_data["email"],
        name: connected_account.auth_data["name"],
        calendars: calendars || [],
        selected_calendar_id: connected_account.selected_calendar_id,
        selected_calendar_name: connected_account.selected_calendar_name,
        needs_consent: needs_consent
      }
    end

    # For backward compatibility, include the first account's calendars at the top level
    if result[:accounts].any?
      first_account = result[:accounts].first
      result[:calendars] = first_account[:calendars]
      result[:selected_calendar_id] = first_account[:selected_calendar_id]
      result[:selected_calendar_name] = first_account[:selected_calendar_name]
    end

    render json: result
  end

  # POST /microsoft_calendars
  # Create a new Microsoft Calendar
  def create
    # Find the specified Microsoft connected account or use the first one
    account_id = params[:account_id]
    connected_account = if account_id.present?
                          current_user.connected_accounts.find_by(id: account_id, provider: "microsoft_graph")
    else
                          current_user.connected_accounts.find_by(provider: "microsoft_graph")
    end

    unless connected_account
      render json: { error: "No Microsoft account connected" }, status: :bad_request
      return
    end

    # Validate parameters
    unless params[:name].present?
      render json: { error: "Calendar name is required" }, status: :bad_request
      return
    end

    # Initialize the Microsoft Calendar service
    calendar_service = MicrosoftCalendar::MicrosoftCalendarService.new(connected_account)

    # Create the calendar
    calendar = calendar_service.create_calendar(params[:name], params[:description])

    if calendar
      render json: calendar
    else
      render json: { error: "Failed to create calendar" }, status: :unprocessable_entity
    end
  end

  # GET /microsoft_calendars/check_access
  # Check if calendar access is still valid for all connected accounts
  def check_access
    connected_accounts = current_user.connected_accounts.where(provider: "microsoft_graph")

    if connected_accounts.empty?
      render json: { error: "No Microsoft accounts connected" }, status: :bad_request
      return
    end

    result = { accounts: [] }

    connected_accounts.each do |connected_account|
      # Only check if we need a refresh token, not if the scope is valid
      # This avoids making API calls and triggering token refreshes
      needs_consent = connected_account.needs_refresh_token?

      account_info = {
        id: connected_account.id,
        email: connected_account.auth_data["email"],
        name: connected_account.auth_data["name"],
        needs_consent: needs_consent
      }

      if needs_consent
        # Generate consent URL for this account
        user_email = connected_account.auth_data&.dig("email") || current_user.email
        temp_token = current_user.generate_jwt
        account_info[:consent_url] = "/api/auth/microsoft_graph?prompt=consent&login_hint=#{CGI.escape(user_email)}&state=#{temp_token}"
      end

      result[:accounts] << account_info
    end

    render json: result
  end

  # PUT /microsoft_calendars/select
  # Select a Microsoft Calendar for synchronization
  def select
    # Find the specified Microsoft connected account
    account_id = params[:account_id]

    unless account_id.present?
      render json: { error: "Account ID is required" }, status: :bad_request
      return
    end

    connected_account = current_user.connected_accounts.find_by(id: account_id, provider: "microsoft_graph")

    unless connected_account
      render json: { error: "Microsoft account not found" }, status: :bad_request
      return
    end

    # Validate parameters
    unless params[:calendar_id].present? && params[:calendar_name].present?
      render json: { error: "Calendar ID and name are required" }, status: :bad_request
      return
    end

    # Update the connected account with the selected calendar
    if connected_account.update(
      selected_calendar_id: params[:calendar_id],
      selected_calendar_name: params[:calendar_name]
    )
      # Sync all existing future tasks to the newly selected calendar
      SyncAllTasksToCalendarJob.perform_later(current_user.id, connected_account.id)

      render json: {
        account_id: connected_account.id,
        selected_calendar_id: connected_account.selected_calendar_id,
        selected_calendar_name: connected_account.selected_calendar_name,
        sync_initiated: true
      }
    else
      render json: { error: "Failed to select calendar" }, status: :unprocessable_entity
    end
  end
end
