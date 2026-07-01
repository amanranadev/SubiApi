require "google/apis/calendar_v3"
require "googleauth"

module GoogleCalendar
  class GoogleCalendarService
  attr_reader :calendar_service, :connected_account

  def initialize(connected_account)
    @connected_account = connected_account
    @calendar_service = Google::Apis::CalendarV3::CalendarService.new
    @calendar_service.authorization = authorize
  end

  # List all calendars for the user
  def list_calendars
    response = @calendar_service.list_calendar_lists
    response.items.map do |calendar|
      {
        id: calendar.id,
        name: calendar.summary,
        description: calendar.description,
        primary: calendar.primary || false
      }
    end
  rescue Google::Apis::AuthorizationError, Signet::AuthorizationError => e
    Rails.logger.error "Authorization error: #{e.message}"
    # Return nil to indicate authorization failure (different from empty array)
    nil
  rescue Google::Apis::ClientError, Google::Apis::ServerError => e
    Rails.logger.error "Google Calendar API error: #{e.message}"
    []
  end

  # Create a new calendar
  def create_calendar(name, description = nil)
    calendar = Google::Apis::CalendarV3::Calendar.new(
      summary: name,
      description: description || "Calendar created by OkSubi"
    )

    response = @calendar_service.insert_calendar(calendar)

    {
      id: response.id,
      name: response.summary,
      description: response.description,
      primary: false
    }
  rescue Google::Apis::AuthorizationError => e
    Rails.logger.error "Authorization error: #{e.message}"
    nil
  rescue Google::Apis::ClientError, Google::Apis::ServerError => e
    Rails.logger.error "Google Calendar API error: #{e.message}"
    nil
  end

  # List events from a specific calendar
  # Returns an array of simplified event hashes or nil on auth failure
  def list_events(calendar_id, time_min: nil, time_max: nil, max_results: 250)
    # Use start of day by default so users still see events created earlier today.
    time_min ||= Time.current.beginning_of_day.iso8601

    response = @calendar_service.list_events(
      calendar_id,
      single_events: true,
      order_by: "startTime",
      time_min: time_min,
      time_max: time_max,
      max_results: [ max_results, 2500 ].min
    )

    events = response.items || []

    events.map do |event|
      {
        id: event.id,
        summary: event.summary,
        description: event.description,
        start: normalize_event_datetime(event.start),
        end: normalize_event_datetime(event.end),
        location: event.location,
        status: event.status
      }
    end
  rescue Google::Apis::AuthorizationError, Signet::AuthorizationError => e
    Rails.logger.error "Authorization error listing events: #{e.message}"
    nil
  rescue Google::Apis::ClientError, Google::Apis::ServerError => e
    Rails.logger.error "Google Calendar API error listing events: #{e.message}"
    []
  end

  # Delete a calendar event by its Google Calendar event ID
  # Returns :deleted if successfully deleted, :not_found if event doesn't exist on this calendar,
  # :error on API error, :auth_failure on authorization failure
  def delete_calendar_event(calendar_id, event_id)
    @calendar_service.delete_event(calendar_id, event_id)
    Rails.logger.info "Successfully deleted event #{event_id} from calendar #{calendar_id}"
    :deleted
  rescue Google::Apis::ClientError => e
    if e.status_code == 404 || e.status_code == 410
      Rails.logger.info "Event #{event_id} not found on calendar #{calendar_id} (status: #{e.status_code})"
      :not_found
    else
      Rails.logger.error "Google Calendar API error deleting event #{event_id}: #{e.status_code} - #{e.message}"
      :error
    end
  rescue Google::Apis::AuthorizationError, Signet::AuthorizationError => e
    Rails.logger.error "Authorization error deleting event #{event_id}: #{e.message}"
    :auth_failure
  rescue Google::Apis::ServerError => e
    Rails.logger.error "Google Calendar API server error deleting event #{event_id}: #{e.message}"
    :error
  end

  # Update a calendar event directly by its Google Calendar event ID
  # Accepts a hash of fields to update: summary, description, start, end
  # start/end can be ISO 8601 datetime strings (timed) or date strings (all-day)
  # Returns :updated with the simplified event hash, or :not_found, :auth_failure, :error
  def update_calendar_event(calendar_id, event_id, update_params)
    # Fetch the existing event from Google Calendar
    event = @calendar_service.get_event(calendar_id, event_id)

    # Apply only the fields that were provided
    event.summary = update_params[:summary] if update_params.key?(:summary)
    event.description = update_params[:description] if update_params.key?(:description)
    event.start = build_event_datetime(update_params[:start]) if update_params.key?(:start)
    event.end = build_event_datetime(update_params[:end]) if update_params.key?(:end)

    # Push the update to Google Calendar
    updated_event = @calendar_service.update_event(calendar_id, event_id, event)

    Rails.logger.info "Successfully updated event #{event_id} in calendar #{calendar_id}"

    updated_data = {
      id: updated_event.id,
      summary: updated_event.summary,
      description: updated_event.description,
      start: normalize_event_datetime(updated_event.start),
      end: normalize_event_datetime(updated_event.end),
      location: updated_event.location,
      status: updated_event.status
    }

    { status: :updated, event: updated_data }
  rescue Google::Apis::ClientError => e
    if e.status_code == 404 || e.status_code == 410
      Rails.logger.info "Event #{event_id} not found on calendar #{calendar_id} (status: #{e.status_code})"
      { status: :not_found }
    else
      Rails.logger.error "Google Calendar API error updating event #{event_id}: #{e.status_code} - #{e.message}"
      { status: :error, message: e.message }
    end
  rescue Google::Apis::AuthorizationError, Signet::AuthorizationError => e
    Rails.logger.error "Authorization error updating event #{event_id}: #{e.message}"
    { status: :auth_failure }
  rescue Google::Apis::ServerError => e
    Rails.logger.error "Google Calendar API server error updating event #{event_id}: #{e.message}"
    { status: :error, message: e.message }
  end

  # Create a calendar event for a transaction task
  def create_event(transaction_task)
    return nil unless transaction_task.due_date
    return nil unless @connected_account.selected_calendar_id

    create_event_for_account(transaction_task, @connected_account)
  end

  # Create a calendar event for a transaction task using the ConnectedAccountCalendarEvent model
  def create_event_for_account(transaction_task, connected_account)
    return nil unless transaction_task.due_date
    return nil unless connected_account.selected_calendar_id

    # Check if event already exists in database
    existing_event = transaction_task.connected_account_calendar_events.find_by(
      connected_account: connected_account
    )

    # If event exists and has an external_event_id, verify it still exists in Google Calendar
    if existing_event&.external_event_id.present?
      begin
        google_event = @calendar_service.get_event(
          existing_event.external_calendar_id || connected_account.selected_calendar_id,
          existing_event.external_event_id
        )
        Rails.logger.info "Event already exists in Google Calendar for task #{transaction_task.id}: #{existing_event.external_event_id}"
        return google_event
      rescue Google::Apis::ClientError => e
        # Event doesn't exist in Google Calendar anymore, create a new one
        Rails.logger.warn "Event #{existing_event.external_event_id} not found in Google Calendar, creating new event: #{e.message}"
        existing_event.destroy
      end
    end

    transaction_id = transaction_task.parent_transaction.id
    transaction_link = "#{ENV['FRONTEND_URL']}/transactions/details/#{transaction_id}"

    event = Google::Apis::CalendarV3::Event.new(
      summary: transaction_task.name,
      description: "Task from OkSubi: #{transaction_task.description}\n\nView transaction: #{transaction_link}",
      start: {
        date: transaction_task.due_date.to_date.to_s
      },
      end: {
        date: transaction_task.due_date.to_date.to_s
      }
    )

    # Create the event in Google Calendar first
    response = @calendar_service.insert_event(connected_account.selected_calendar_id, event)
    Rails.logger.info "Created Google Calendar event: #{response.id} for task #{transaction_task.id} in calendar #{connected_account.selected_calendar_id}"

    # Create or update the ConnectedAccountCalendarEvent record
    # Handle race conditions by catching duplicate key errors
    begin
      calendar_event = transaction_task.connected_account_calendar_events.find_or_create_by(
        connected_account: connected_account
      ) do |ce|
        ce.external_event_id = response.id
        ce.external_calendar_id = connected_account.selected_calendar_id
      end

      # If the record already existed, update it with the new event ID
      if calendar_event.persisted? && calendar_event.external_event_id != response.id
        calendar_event.update(
          external_event_id: response.id,
          external_calendar_id: connected_account.selected_calendar_id
        )
        Rails.logger.info "Updated ConnectedAccountCalendarEvent record for task #{transaction_task.id}"
      end
    rescue ActiveRecord::RecordNotUnique, PG::UniqueViolation => e
      # Handle race condition: another job already created the record
      Rails.logger.warn "Duplicate calendar event record detected for task #{transaction_task.id}, attempting to update existing record: #{e.message}"

      # Try to find and update the existing record
      calendar_event = transaction_task.connected_account_calendar_events.find_by(
        connected_account: connected_account
      )

      if calendar_event
        # Only update if the external_event_id is different
        if calendar_event.external_event_id != response.id
          calendar_event.update(
            external_event_id: response.id,
            external_calendar_id: connected_account.selected_calendar_id
          )
          Rails.logger.info "Updated existing ConnectedAccountCalendarEvent record for task #{transaction_task.id}"
        else
          Rails.logger.info "Event record already exists with correct external_event_id for task #{transaction_task.id}"
        end
      else
        Rails.logger.error "Failed to find existing calendar event record after duplicate key error for task #{transaction_task.id}"
        # Event was created in Google Calendar but we couldn't save the reference
        # Return the response anyway since the event exists
      end
    end

    response
  rescue Google::Apis::AuthorizationError => e
    Rails.logger.error "Authorization error creating calendar event for task #{transaction_task.id}: #{e.message}"
    nil
  rescue Google::Apis::ClientError, Google::Apis::ServerError => e
    Rails.logger.error "Google Calendar API error creating event for task #{transaction_task.id}: #{e.message}"
    nil
  rescue => e
    Rails.logger.error "Unexpected error creating calendar event for task #{transaction_task.id}: #{e.class.name} - #{e.message}"
    Rails.logger.error e.backtrace.join("\n")
    nil
  end

  # Update a calendar event for a transaction task
  def update_event(transaction_task)
    return nil unless transaction_task.due_date

    # Find the ConnectedAccountCalendarEvent for this task and account
    calendar_event = transaction_task.connected_account_calendar_events.find_by(
      connected_account: @connected_account
    )

    return nil unless calendar_event

    update_event_for_account(transaction_task, calendar_event)
  end

  # Update a calendar event for a transaction task using the ConnectedAccountCalendarEvent model
  def update_event_for_account(transaction_task, calendar_event)
    return nil unless transaction_task.due_date
    return nil unless calendar_event.external_event_id.present?
    return nil unless calendar_event.external_calendar_id.present?

    # Get the existing event
    event = @calendar_service.get_event(
      calendar_event.external_calendar_id,
      calendar_event.external_event_id
    )

    # Update the event properties
    transaction_id = transaction_task.parent_transaction.id
    transaction_link = "#{ENV['FRONTEND_URL']}/transactions/details/#{transaction_id}"

    event.summary = transaction_task.name
    event.description = "Task from OkSubi: #{transaction_task.description}\n\nView transaction: #{transaction_link}"
    event.start = { date: transaction_task.due_date.to_date.to_s }
    event.end = { date: transaction_task.due_date.to_date.to_s }

    # Update the event
    @calendar_service.update_event(
      calendar_event.external_calendar_id,
      calendar_event.external_event_id,
      event
    )
  rescue Google::Apis::AuthorizationError => e
    Rails.logger.error "Authorization error: #{e.message}"
    nil
  rescue Google::Apis::ClientError, Google::Apis::ServerError => e
    Rails.logger.error "Google Calendar API error: #{e.message}"
    nil
  end

  # Delete a calendar event for a transaction task
  def delete_event(transaction_task)
    # Find the ConnectedAccountCalendarEvent for this task and account
    calendar_event = transaction_task.connected_account_calendar_events.find_by(
      connected_account: @connected_account
    )

    return nil unless calendar_event

    delete_event_for_account(transaction_task, calendar_event)
  end

  # Delete a calendar event using the ConnectedAccountCalendarEvent model
  def delete_event_for_account(transaction_task, calendar_event)
    return false unless calendar_event.external_event_id.present?
    return false unless calendar_event.external_calendar_id.present?

    Rails.logger.info "Deleting Google Calendar event: #{calendar_event.external_event_id} for task #{transaction_task.id} from calendar #{calendar_event.external_calendar_id}"

    # Try to delete the event from Google Calendar
    begin
      @calendar_service.delete_event(
        calendar_event.external_calendar_id,
        calendar_event.external_event_id
      )
      Rails.logger.info "Successfully deleted event #{calendar_event.external_event_id} from Google Calendar"
    rescue Google::Apis::ClientError => e
      # If event doesn't exist (404) or already deleted (410), that's okay
      if e.status_code == 404 || e.status_code == 410
        Rails.logger.info "Event #{calendar_event.external_event_id} not found or already deleted in Google Calendar (status: #{e.status_code})"
      else
        Rails.logger.error "Failed to delete event from Google Calendar: #{e.status_code} - #{e.message}"
        raise
      end
    end

    # Delete the ConnectedAccountCalendarEvent record
    calendar_event.destroy
    Rails.logger.info "Deleted ConnectedAccountCalendarEvent record for task #{transaction_task.id}"

    true
  rescue Google::Apis::AuthorizationError => e
    Rails.logger.error "Authorization error deleting calendar event for task #{transaction_task.id}: #{e.message}"
    false
  rescue Google::Apis::ClientError, Google::Apis::ServerError => e
    Rails.logger.error "Google Calendar API error deleting event for task #{transaction_task.id}: #{e.status_code} - #{e.message}"
    false
  rescue => e
    Rails.logger.error "Unexpected error deleting calendar event for task #{transaction_task.id}: #{e.class.name} - #{e.message}"
    Rails.logger.error e.backtrace.join("\n")
    false
  end


  private

  # Builds a Google Calendar EventDateTime hash from an ISO 8601 string.
  # If the string contains a time component (includes "T"), it creates a timed event.
  # If it's a date-only string (e.g. "2026-02-21"), it creates an all-day event.
  def build_event_datetime(datetime_string)
    return nil if datetime_string.blank?

    if datetime_string.include?("T")
      # Timed event: "2026-02-21T10:00:00Z" or "2026-02-21T10:00:00-05:00"
      Google::Apis::CalendarV3::EventDateTime.new(date_time: DateTime.parse(datetime_string))
    else
      # All-day event: "2026-02-21"
      Google::Apis::CalendarV3::EventDateTime.new(date: Date.parse(datetime_string))
    end
  end

  # Normalizes a Google Calendar EventDateTime to an ISO 8601 string.
  # Timed events use date_time; all-day events use date.
  def normalize_event_datetime(event_datetime)
    return nil unless event_datetime

    if event_datetime.date_time
      event_datetime.date_time.iso8601
    elsif event_datetime.date
      # All-day events: date may be a Date object or a String depending on gem version
      date = event_datetime.date
      date = Date.parse(date) if date.is_a?(String)
      date.to_datetime.iso8601
    end
  end

  def authorize
    # Get a valid access token (this will refresh if needed)
    access_token = @connected_account.valid_access_token

    unless access_token
      raise Signet::AuthorizationError, "Unable to obtain valid access token"
    end

    # Create authorization object with the valid token
    authorization = Google::Auth::UserRefreshCredentials.new(
      client_id: ENV["GOOGLE_CLIENT_ID"],
      client_secret: ENV["GOOGLE_CLIENT_SECRET"],
      scope: "https://www.googleapis.com/auth/calendar",
      access_token: access_token,
      refresh_token: @connected_account.auth_data["refresh_token"]
    )

    # Set expiration time if available
    if @connected_account.auth_data["expires_at"]
      authorization.expires_at = Time.at(@connected_account.auth_data["expires_at"].to_i / 1000)
    end

    authorization
  end
  end
end
