require "calendav"
require "icalendar"

module AppleCalendar
  class AppleCalendarService
    attr_reader :client, :connected_account

    def initialize(connected_account)
      @connected_account = connected_account
      @client = create_calendav_client
    end

    # List all calendars for the user
    def list_calendars
      return nil unless @client

      calendars = @client.calendars.list
      calendars.map do |calendar|
        {
          id: calendar.url,
          name: calendar.display_name || "Unnamed Calendar",
          description: calendar.description || calendar.display_name,
          primary: calendar.url.include?("calendar") && calendar.url.include?("home") # Basic heuristic for primary calendar
        }
      end
    rescue => e
      if e.message.include?("401") || e.message.include?("Unauthorized") || e.message.include?("Authentication")
        Rails.logger.error "Apple CalDAV authorization error: #{e.message}"
        # Return nil to indicate authorization failure (different from empty array)
        nil
      else
        Rails.logger.error "Apple CalDAV API error: #{e.message}"
        []
      end
    end

    # Create a new calendar
    def create_calendar(name, description = nil)
      return nil unless @client

      # Generate a unique identifier for the calendar
      identifier = SecureRandom.uuid

      calendar_url = @client.calendars.create(identifier, display_name: name, description: description)

      {
        id: calendar_url,
        name: name,
        description: description || "Calendar created by OkSubi",
        primary: false
      }
    rescue => e
      Rails.logger.error "Apple CalDAV error creating calendar: #{e.message}"
      nil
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
      return nil unless @client

      transaction_id = transaction_task.parent_transaction.id
      transaction_link = "#{ENV['FRONTEND_URL']}/transactions/details/#{transaction_id}"

      # Create iCalendar event using the icalendar gem
      ical = Icalendar::Calendar.new
      ical.event do |event|
        event.uid = SecureRandom.uuid
        event.dtstart = Icalendar::Values::Date.new(transaction_task.due_date.to_date)
        event.dtend = Icalendar::Values::Date.new(transaction_task.due_date.to_date)
        event.summary = transaction_task.name
        event.description = "Task from OkSubi: #{transaction_task.description}\n\nView transaction: #{transaction_link}"
        event.created = DateTime.now
        event.last_modified = DateTime.now
      end
      ical.publish

      # Generate a unique identifier for the event
      identifier = "#{SecureRandom.uuid}.ics"

      # Create the event
      event_scaffold = @client.events.create(
        connected_account.selected_calendar_id,
        identifier,
        ical.to_ical
      )

      # Create or update the ConnectedAccountCalendarEvent record
      calendar_event = transaction_task.connected_account_calendar_events.find_or_initialize_by(
        connected_account: connected_account
      )

      calendar_event.update(
        external_event_id: event_scaffold.url,
        external_calendar_id: connected_account.selected_calendar_id
      )

      event_scaffold
    rescue => e
      Rails.logger.error "Apple CalDAV error creating event: #{e.message}"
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
      return nil unless @client

      transaction_id = transaction_task.parent_transaction.id
      transaction_link = "#{ENV['FRONTEND_URL']}/transactions/details/#{transaction_id}"

      # Create updated iCalendar event
      ical = Icalendar::Calendar.new
      ical.event do |event|
        event.uid = extract_uid_from_event_url(calendar_event.external_event_id)
        event.dtstart = Icalendar::Values::Date.new(transaction_task.due_date.to_date)
        event.dtend = Icalendar::Values::Date.new(transaction_task.due_date.to_date)
        event.summary = transaction_task.name
        event.description = "Task from OkSubi: #{transaction_task.description}\n\nView transaction: #{transaction_link}"
        event.last_modified = DateTime.now
      end
      ical.publish

      # Update the event
      @client.events.update(calendar_event.external_event_id, ical.to_ical)
    rescue => e
      Rails.logger.error "Apple CalDAV error updating event: #{e.message}"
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
      return false unless @client

      # Try to delete the event from Apple Calendar
      @client.events.delete(calendar_event.external_event_id)

      # Delete the ConnectedAccountCalendarEvent record
      calendar_event.destroy

      true
    rescue => e
      Rails.logger.error "Apple CalDAV error deleting event: #{e.message}"
      nil
    end

    private

    def create_calendav_client
      return nil unless @connected_account.has_valid_apple_credentials?

      username = @connected_account.auth_data["username"]
      app_password = @connected_account.auth_data["app_password"]

      begin
        credentials = Calendav.credentials(:apple, username, app_password)
        Calendav.client(credentials)
      rescue => e
        Rails.logger.error "Failed to create Apple CalDAV client: #{e.message}"
        nil
      end
    end

    # Extract UID from CalDAV event URL - this is a simplified approach
    # In practice, you might need to parse the actual event to get the UID
    def extract_uid_from_event_url(event_url)
      # Extract the filename without extension as UID
      File.basename(event_url, ".ics")
    end
  end
end
