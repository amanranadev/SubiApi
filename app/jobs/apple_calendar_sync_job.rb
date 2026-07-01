class AppleCalendarSyncJob < ActiveJob::Base
  queue_as :default

  def perform(task_id)
    task = TransactionTask.find_by(id: task_id)
    return unless task

    # Find all Apple calendar connected accounts for this user
    apple_accounts = task.parent_transaction.user.connected_accounts.where(provider: "apple_calendar")

    apple_accounts.each do |connected_account|
      next unless connected_account.selected_calendar_id

      begin
        calendar_service = AppleCalendar::AppleCalendarService.new(connected_account)

        if task.completed?
          # If task is completed, try to delete the calendar event
          calendar_service.delete_event(task)
          Rails.logger.info "Deleted Apple calendar event for completed task #{task.id}"
        else
          # Find existing calendar event for this task and account
          existing_event = task.connected_account_calendar_events.find_by(connected_account: connected_account)

          if existing_event
            # Update existing event
            calendar_service.update_event(task)
            Rails.logger.info "Updated Apple calendar event for task #{task.id}"
          else
            # Create new event
            calendar_service.create_event(task)
            Rails.logger.info "Created Apple calendar event for task #{task.id}"
          end
        end
      rescue => e
        Rails.logger.error "Error syncing task #{task.id} to Apple calendar (account #{connected_account.id}): #{e.message}"
        # Continue with other accounts even if one fails
      end
    end
  end
end
