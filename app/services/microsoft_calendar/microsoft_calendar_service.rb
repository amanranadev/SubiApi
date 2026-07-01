require "httparty"

module MicrosoftCalendar
  class MicrosoftCalendarService
    include HTTParty
    base_uri "https://graph.microsoft.com/v1.0"

    attr_reader :connected_account

    def initialize(connected_account)
      @connected_account = connected_account
    end

    # List all calendars for the user
    def list_calendars
      response = self.class.get("/me/calendars",
        headers: auth_headers
      )

      if response.code == 401
        Rails.logger.error "Authorization error: #{response.body}"
        # Return nil to indicate authorization failure (different from empty array)
        nil
      elsif response.success?
        calendars = response.parsed_response["value"] || []
        calendars.map do |calendar|
          {
            id: calendar["id"],
            name: calendar["name"],
            description: calendar["name"], # Microsoft doesn't have a separate description field
            is_primary: calendar["isDefaultCalendar"] || false,
            can_write: calendar["canEdit"] || true
          }
        end
      else
        Rails.logger.error "Microsoft Graph API error: #{response.code} - #{response.body}"
        []
      end
    rescue => e
      Rails.logger.error "Error listing calendars: #{e.message}"
      []
    end

    # Create a new calendar
    def create_calendar(name, description = nil)
      calendar_data = {
        name: name
      }

      response = self.class.post("/me/calendars",
        headers: auth_headers.merge("Content-Type" => "application/json"),
        body: calendar_data.to_json
      )

      if response.success?
        calendar = response.parsed_response
        {
          id: calendar["id"],
          name: calendar["name"],
          description: calendar["name"],
          is_primary: false
        }
      else
        Rails.logger.error "Failed to create calendar: #{response.code} - #{response.body}"
        nil
      end
    rescue => e
      Rails.logger.error "Error creating calendar: #{e.message}"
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

      transaction_id = transaction_task.parent_transaction.id
      transaction_link = "#{ENV['FRONTEND_URL']}/transactions/details/#{transaction_id}"

      # Microsoft Graph uses different date format
      start_date = transaction_task.due_date.to_date
      end_date = start_date + 1.day

      event_data = {
        subject: transaction_task.name,
        body: {
          contentType: "HTML",
          content: "Task from OkSubi: #{transaction_task.description}\n\nView transaction: #{transaction_link}"
        },
        start: {
          dateTime: start_date.beginning_of_day.iso8601,
          timeZone: "UTC"
        },
        end: {
          dateTime: end_date.beginning_of_day.iso8601,
          timeZone: "UTC"
        },
        isAllDay: true
      }

      response = self.class.post("/me/calendars/#{connected_account.selected_calendar_id}/events",
        headers: auth_headers.merge("Content-Type" => "application/json"),
        body: event_data.to_json
      )

      if response.success?
        # Create or update the ConnectedAccountCalendarEvent record
        calendar_event = transaction_task.connected_account_calendar_events.find_or_initialize_by(
          connected_account: connected_account
        )

        calendar_event.update(
          external_event_id: response.parsed_response["id"],
          external_calendar_id: connected_account.selected_calendar_id
        )

        response.parsed_response
      else
        Rails.logger.error "Failed to create event: #{response.code} - #{response.body}"
        nil
      end
    rescue => e
      Rails.logger.error "Error creating event: #{e.message}"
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

      transaction_id = transaction_task.parent_transaction.id
      transaction_link = "#{ENV['FRONTEND_URL']}/transactions/details/#{transaction_id}"

      # Microsoft Graph uses different date format
      start_date = transaction_task.due_date.to_date
      end_date = start_date + 1.day

      event_data = {
        subject: transaction_task.name,
        body: {
          contentType: "HTML",
          content: "Task from OkSubi: #{transaction_task.description}\n\nView transaction: #{transaction_link}"
        },
        start: {
          dateTime: start_date.beginning_of_day.iso8601,
          timeZone: "UTC"
        },
        end: {
          dateTime: end_date.beginning_of_day.iso8601,
          timeZone: "UTC"
        },
        isAllDay: true
      }

      # Update the event
      response = self.class.patch("/me/calendars/#{calendar_event.external_calendar_id}/events/#{calendar_event.external_event_id}",
        headers: auth_headers.merge("Content-Type" => "application/json"),
        body: event_data.to_json
      )

      if response.success?
        response.parsed_response
      else
        Rails.logger.error "Failed to update event: #{response.code} - #{response.body}"
        nil
      end
    rescue => e
      Rails.logger.error "Error updating event: #{e.message}"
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

    # Delete a calendar event for a transaction task using the ConnectedAccountCalendarEvent model
    def delete_event_for_account(transaction_task, calendar_event)
      return false unless calendar_event.external_event_id.present?
      return false unless calendar_event.external_calendar_id.present?

      response = self.class.delete("/me/calendars/#{calendar_event.external_calendar_id}/events/#{calendar_event.external_event_id}",
        headers: auth_headers
      )

      if response.success? || response.code == 404
        # Destroy the ConnectedAccountCalendarEvent record
        calendar_event.destroy
        true
      else
        Rails.logger.error "Failed to delete event: #{response.code} - #{response.body}"
        false
      end
    rescue => e
      Rails.logger.error "Error deleting event: #{e.message}"
      false
    end

    private

    def valid_access_token
      @connected_account.valid_access_token
    end

    def auth_headers
      {
        "Authorization" => "Bearer #{valid_access_token}"
      }
    end
  end
end
