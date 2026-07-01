class SyncAllTasksToCalendarJob < ActiveJob::Base
  queue_as :default

  def perform(user_id, connected_account_id)
    user = User.find_by(id: user_id)
    return unless user

    connected_account = user.connected_accounts.find_by(id: connected_account_id)
    return unless connected_account
    return unless connected_account.selected_calendar_id

    # Broadcast job started
    JobNotificationService.broadcast_job_started(
      self.class.name,
      job_id,
      user_id,
      { connected_account_id: connected_account_id }
    )

    # Find all future tasks for this user that are not completed
    future_tasks = TransactionTask
      .joins(:parent_transaction)
      .where(parent_transaction: { user_id: user_id })
      .where("due_date >= ?", Date.current)
      .where(completed: false)

    total_tasks_count = future_tasks.count
    Rails.logger.info "Syncing #{total_tasks_count} future tasks to #{connected_account.provider} calendar"

    # Sync each task
    synced_count = 0
    future_tasks.find_each do |task|
      begin
        # Trigger the appropriate sync job based on provider
        case connected_account.provider
        when "google_oauth2"
          GoogleCalendarSyncJob.perform_now(task.id)
        when "microsoft_graph"
          MicrosoftCalendarSyncJob.perform_now(task.id)
        when "apple_calendar"
          AppleCalendarSyncJob.perform_now(task.id)
        end
        synced_count += 1
      rescue => e
        Rails.logger.error "Error syncing task #{task.id}: #{e.message}"
      end
    end

    # Broadcast job completed
    JobNotificationService.broadcast_job_completed(
      self.class.name,
      job_id,
      user_id,
      {
        connected_account_id: connected_account_id,
        tasks_synced: synced_count,
        total_tasks: total_tasks_count
      }
    )
  rescue => e
    Rails.logger.error "Error in SyncAllTasksToCalendarJob: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")

    # Broadcast job failed
    JobNotificationService.broadcast_job_failed(
      self.class.name,
      job_id,
      user_id,
      e.message
    )
  end
end
