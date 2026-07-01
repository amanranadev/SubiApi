class GoogleCalendarsController < ApplicationController
  # GET /google_calendars
  # List all Google Calendars for the current user from all connected Google accounts
  def index
    # Find all of the user's Google connected accounts
    connected_accounts = current_user.connected_accounts.where(provider: "google_oauth2")

    if connected_accounts.empty?
      render json: { error: "No Google accounts connected" }, status: :bad_request
      return
    end

    # Initialize result structure
    result = {
      accounts: []
    }

    # Process each connected account
    connected_accounts.each do |connected_account|
      # Initialize the Google Calendar service
      calendar_service = GoogleCalendar::GoogleCalendarService.new(connected_account)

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

  # GET /google_calendars/events
  # Fetch events from the user's selected Google Calendar(s) for display as tasks
  def events
    connected_accounts = current_user.connected_accounts.where(provider: "google_oauth2")

    if connected_accounts.empty?
      render json: { error: "No Google accounts connected" }, status: :bad_request
      return
    end

    # Optional query params for filtering
    time_min = params[:time_min]
    time_max = params[:time_max]
    max_results = params[:max_results]&.to_i

    all_events = []

    connected_accounts.each do |connected_account|
      next unless connected_account.selected_calendar_id

      calendar_service = GoogleCalendar::GoogleCalendarService.new(connected_account)

      opts = {}
      opts[:time_min] = time_min if time_min.present?
      opts[:time_max] = time_max if time_max.present?
      opts[:max_results] = max_results if max_results.present?

      events = calendar_service.list_events(connected_account.selected_calendar_id, **opts)

      if events.nil?
        # Authorization failure for this account — skip but log
        Rails.logger.warn "Authorization failed fetching events for connected account #{connected_account.id}"
        next
      end

      all_events.concat(events)
    end

    # Sort combined events by start time ascending
    all_events.sort_by! { |e| e[:start] || "" }

    render json: { events: all_events }
  end

  # DELETE /google_calendars/events/:event_id
  # Delete a specific event from the user's selected Google Calendar
  def destroy_event
    event_id = params[:event_id]

    unless event_id.present?
      render json: { error: "Event ID is required" }, status: :bad_request
      return
    end

    connected_accounts = current_user.connected_accounts.where(provider: "google_oauth2")

    if connected_accounts.empty?
      render json: { error: "No Google accounts connected" }, status: :bad_request
      return
    end

    deleted = false

    connected_accounts.each do |connected_account|
      next unless connected_account.selected_calendar_id

      calendar_service = GoogleCalendar::GoogleCalendarService.new(connected_account)
      result = calendar_service.delete_calendar_event(connected_account.selected_calendar_id, event_id)

      if result == :deleted
        deleted = true
        break
      end
      # :not_found means event doesn't exist on this calendar — try next account
      # :auth_failure / :error — also try next account
    end

    if deleted
      render json: { success: true }, status: :ok
    else
      render json: { error: "Event not found or could not be deleted" }, status: :not_found
    end
  end

  # PATCH /google_calendars/events/:event_id
  # Update a specific event in the user's selected Google Calendar
  # Accepts: summary, description, start (ISO 8601), end (ISO 8601)
  def update_event
    event_id = params[:event_id]

    unless event_id.present?
      render json: { error: "Event ID is required" }, status: :bad_request
      return
    end

    # Collect only the allowed update fields
    update_params = {}
    update_params[:summary] = params[:summary] if params.key?(:summary)
    update_params[:description] = params[:description] if params.key?(:description)
    update_params[:start] = params[:start] if params.key?(:start)
    update_params[:end] = params[:end] if params.key?(:end)

    if update_params.empty?
      render json: { error: "No update fields provided. Allowed fields: summary, description, start, end" }, status: :bad_request
      return
    end

    connected_accounts = current_user.connected_accounts.where(provider: "google_oauth2")

    if connected_accounts.empty?
      render json: { error: "No Google accounts connected" }, status: :bad_request
      return
    end

    connected_accounts.each do |connected_account|
      next unless connected_account.selected_calendar_id

      calendar_service = GoogleCalendar::GoogleCalendarService.new(connected_account)
      result = calendar_service.update_calendar_event(connected_account.selected_calendar_id, event_id, update_params)

      case result[:status]
      when :updated
        render json: { event: result[:event] }, status: :ok
        return
      when :not_found
        # Event not on this calendar — try next account
        Rails.logger.info "Event #{event_id} not found on calendar #{connected_account.selected_calendar_id} for account #{connected_account.id}. Checking other calendars."
      when :auth_failure
        Rails.logger.warn "Authorization error updating event #{event_id} for account #{connected_account.id}. Skipping."
      when :error
        Rails.logger.error "API error updating event #{event_id} for account #{connected_account.id}. Skipping."
      end
    end

    render json: { error: "Event not found or could not be updated" }, status: :not_found
  end

  # POST /google_calendars
  # Create a new Google Calendar
  def create
    # Find the specified Google connected account or use the first one
    account_id = params[:account_id]
    connected_account = if account_id.present?
                          current_user.connected_accounts.find_by(id: account_id, provider: "google_oauth2")
    else
                          current_user.connected_accounts.find_by(provider: "google_oauth2")
    end

    unless connected_account
      render json: { error: "No Google account connected" }, status: :bad_request
      return
    end

    # Validate parameters
    unless params[:name].present?
      render json: { error: "Calendar name is required" }, status: :bad_request
      return
    end

    # Initialize the Google Calendar service
    calendar_service = GoogleCalendar::GoogleCalendarService.new(connected_account)

    # Create the calendar
    calendar = calendar_service.create_calendar(params[:name], params[:description])

    if calendar
      render json: calendar
    else
      render json: { error: "Failed to create calendar" }, status: :unprocessable_entity
    end
  end

  # GET /google_calendars/check_access
  # Check if calendar access is still valid for all connected accounts
  def check_access
    connected_accounts = current_user.connected_accounts.where(provider: "google_oauth2")

    if connected_accounts.empty?
      render json: { error: "No Google accounts connected" }, status: :bad_request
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
        account_info[:consent_url] = "/api/auth/google_oauth2?prompt=consent&login_hint=#{CGI.escape(user_email)}&state=#{temp_token}"
      end

      result[:accounts] << account_info
    end

    render json: result
  end

  # PUT /google_calendars/select
  # Select a Google Calendar for synchronization
  def select
    # Find the specified Google connected account
    account_id = params[:account_id]

    unless account_id.present?
      render json: { error: "Account ID is required" }, status: :bad_request
      return
    end

    connected_account = current_user.connected_accounts.find_by(id: account_id, provider: "google_oauth2")

    unless connected_account
      render json: { error: "Google account not found" }, status: :bad_request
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
