class UpdateTransactionTaskStatusJob < ActiveJob::Base
  queue_as :default

  def perform
    Rails.logger.info "Starting UpdateTransactionTaskStatusJob"

    # Find all transaction tasks that are not completed and not already past_due
    # Exclude tasks from deleted or inactive transactions
    # We need to update tasks that might have become past_due or changed status
    tasks_to_update = TransactionTask.joins(:parent_transaction)
                                   .where(completed: false)
                                   .where.not(status: :PAST_DUE)
                                   .where(transactions: { deleted: false, is_active: true })

    updated_count = 0

    tasks_to_update.find_each do |task|
      old_status = task.status

      # Call the private method to update status
      task.send(:update_status_from_due_date)

      if task.status != old_status
        task.save!
        updated_count += 1
        Rails.logger.debug "Updated TransactionTask #{task.id} status from #{old_status} to #{task.status}"
      end
    end

    Rails.logger.info "UpdateTransactionTaskStatusJob completed. Updated #{updated_count} tasks."
  end
end
