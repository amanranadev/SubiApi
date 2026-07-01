class AppleCalendarsController < ApplicationController
  before_action :authenticate_user

  # GET /apple_calendars
  # List all Apple Calendars for the current user from all connected Apple accounts
  def index
    # Find all of the user's Apple connected accounts
    connected_accounts = current_user.connected_accounts.where(provider: "apple_calendar")

    if connected_accounts.empty?
      render json: { accounts: [], calendars: [] }
      return
    end

    # Initialize result structure
    result = {
      accounts: []
    }

    # Process each connected account
    connected_accounts.each do |connected_account|
      # Initialize the Apple Calendar service
      calendar_service = AppleCalendar::AppleCalendarService.new(connected_account)

      # Get the list of calendars
      calendars = calendar_service.list_calendars

      # Check if authorization failed (nil means auth error, [] means no calendars)
      needs_consent = calendars.nil?

      # Add account info and calendars to the result
      result[:accounts] << {
        id: connected_account.id,
        username: connected_account.auth_data["username"],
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

  # POST /apple_calendars
  # Create a new Apple Calendar
  def create
    # Find the specified Apple connected account or use the first one
    account_id = params[:account_id]
    connected_account = if account_id.present?
                          current_user.connected_accounts.find_by(id: account_id, provider: "apple_calendar")
    else
                          current_user.connected_accounts.find_by(provider: "apple_calendar")
    end

    unless connected_account
      render json: { error: "No Apple calendar account connected" }, status: :bad_request
      return
    end

    # Validate parameters
    unless params[:name].present?
      render json: { error: "Calendar name is required" }, status: :bad_request
      return
    end

    # Initialize the Apple Calendar service
    calendar_service = AppleCalendar::AppleCalendarService.new(connected_account)

    # Create the calendar
    calendar = calendar_service.create_calendar(params[:name], params[:description])

    if calendar
      render json: calendar
    else
      render json: { error: "Failed to create calendar" }, status: :unprocessable_entity
    end
  end

  # POST /apple_calendars/connect
  # Connect an Apple calendar account using username and app-specific password
  def connect
    # Validate parameters
    unless params[:username].present? && params[:app_password].present?
      render json: { error: "Username and app-specific password are required" }, status: :bad_request
      return
    end

    begin
      # Test the credentials by trying to create a calendav client
      credentials = Calendav.credentials(:apple, params[:username], params[:app_password])
      test_client = Calendav.client(credentials)

      # Try to get the principal URL to verify credentials
      principal_url = test_client.principal_url

      unless principal_url.present?
        render json: { error: "Invalid credentials - unable to connect to Apple calendar" }, status: :unauthorized
        return
      end

      # Create the connected account
      connected_account = ConnectedAccount.create_apple_calendar_account(
        current_user,
        params[:username],
        params[:app_password],
        params[:name]
      )

      render json: {
        account_id: connected_account.id,
        username: connected_account.auth_data["username"],
        name: connected_account.auth_data["name"],
        message: "Apple calendar account connected successfully"
      }
    rescue => e
      Rails.logger.error "Failed to connect Apple calendar account: #{e.message}"
      render json: { error: "Failed to connect to Apple calendar. Please check your credentials." }, status: :unauthorized
    end
  end

  # GET /apple_calendars/check_access
  # Check if calendar access is still valid for all connected accounts
  def check_access
    connected_accounts = current_user.connected_accounts.where(provider: "apple_calendar")

    if connected_accounts.empty?
      render json: { accounts: [] }
      return
    end

    result = { accounts: [] }

    connected_accounts.each do |connected_account|
      # Check if we have valid Apple credentials
      needs_consent = !connected_account.has_valid_apple_credentials?

      account_info = {
        id: connected_account.id,
        username: connected_account.auth_data["username"],
        name: connected_account.auth_data["name"],
        needs_consent: needs_consent
      }

      if needs_consent
        # For Apple, we need to re-enter credentials rather than OAuth consent
        account_info[:requires_reconnection] = true
      end

      result[:accounts] << account_info
    end

    render json: result
  end

  # PUT /apple_calendars/select
  # Select an Apple Calendar for synchronization
  def select
    # Find the specified Apple connected account
    account_id = params[:account_id]

    unless account_id.present?
      render json: { error: "Account ID is required" }, status: :bad_request
      return
    end

    connected_account = current_user.connected_accounts.find_by(id: account_id, provider: "apple_calendar")

    unless connected_account
      render json: { error: "Apple calendar account not found" }, status: :bad_request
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
