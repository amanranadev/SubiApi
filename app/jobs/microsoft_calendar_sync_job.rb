class MicrosoftCalendarSyncJob < ActiveJob::Base
  queue_as :default

  def perform(transaction_task_id)
    # Find the transaction task
    transaction_task = TransactionTask.find_by(id: transaction_task_id)
    return unless transaction_task

    # Get the user from the transaction
    user = transaction_task.parent_transaction.user
    return unless user

    # Broadcast job started
    JobNotificationService.broadcast_job_started(
      self.class.name,
      job_id,
      user.id,
      { transaction_task_id: transaction_task_id }
    )

    # Find all of the user's Microsoft connected accounts
    connected_accounts = user.connected_accounts.where(provider: "microsoft_graph")
    return if connected_accounts.empty?

    # Process each connected account
    connected_accounts.each do |connected_account|
      # Skip accounts without a selected calendar
      next unless connected_account.selected_calendar_id

      # Initialize the Microsoft Calendar service
      calendar_service = MicrosoftCalendar::MicrosoftCalendarService.new(connected_account)

      # Find or initialize a calendar event for this task and account
      calendar_event = transaction_task.connected_account_calendar_events.find_or_initialize_by(
        connected_account: connected_account
      )

      # If the task has a due date and is not completed
      if transaction_task.due_date.present? && !transaction_task.completed
        if calendar_event.persisted? && calendar_event.external_event_id.present?
          # Update the existing event
          result = calendar_service.update_event_for_account(transaction_task, calendar_event)
        else
          # Create a new event
          result = calendar_service.create_event_for_account(transaction_task, connected_account)
        end
      elsif calendar_event.persisted? && calendar_event.external_event_id.present?
        # If the task is completed or has no due date, delete the event
        calendar_service.delete_event_for_account(transaction_task, calendar_event)
      end
    end

    # Broadcast job completed
    JobNotificationService.broadcast_job_completed(
      self.class.name,
      job_id,
      user.id,
      { transaction_task_id: transaction_task_id, status: "synced" }
    )
  rescue => e
    Rails.logger.error "Error syncing transaction task #{transaction_task_id} with Microsoft Calendar: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")

    # Broadcast job failed
    JobNotificationService.broadcast_job_failed(
      self.class.name,
      job_id,
      user.id,
      e.message
    )
  end
end
