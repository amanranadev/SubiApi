class JobNotificationService
  def self.broadcast_job_started(job_class, job_id, user_id, job_params = {})
    message = {
      type: "job_started",
      job_class: job_class,
      job_id: job_id,
      status: "running",
      started_at: Time.current,
      job_params: job_params
    }

    broadcast_to_user(user_id, message)
  end

  def self.broadcast_job_completed(job_class, job_id, user_id, result = {})
    # Block transaction_data if upload is cancelled
    if result[:transaction_data].present? && result[:user_upload_id].present?
      user_upload = UserUpload.find(result[:user_upload_id])
      user_upload.reload

      if user_upload.processing_cancelled?
        Rails.logger.error "[DRAFT_TRACKER] BLOCKED: Upload cancelled - NOT sending transaction_data: #{result[:user_upload_id]}"
        return
      end

      # Double-check with fresh query
      user_upload = UserUpload.find(result[:user_upload_id])
      if user_upload.processing_cancelled?
        Rails.logger.error "[DRAFT_TRACKER] BLOCKED: Upload cancelled - NOT sending transaction_data: #{result[:user_upload_id]}"
        return
      end
    end

    message = {
      type: "job_completed",
      job_class: job_class,
      job_id: job_id,
      status: "completed",
      completed_at: Time.current,
      result: result
    }

    broadcast_to_user(user_id, message)
  end

  def self.broadcast_job_failed(job_class, job_id, user_id, error_message = nil)
    message = {
      type: "job_failed",
      job_class: job_class,
      job_id: job_id,
      status: "failed",
      failed_at: Time.current,
      error: error_message
    }

    broadcast_to_user(user_id, message)
  end

  def self.broadcast_job_progress(job_class, job_id, user_id, progress_data = {})
    message = {
      type: "job_progress",
      job_class: job_class,
      job_id: job_id,
      status: "running",
      progress: progress_data,
      updated_at: Time.current
    }

    broadcast_to_user(user_id, message)
  end

  def self.broadcast_streaming_update(job_class, job_id, user_id, streaming_data = {})
    message = {
      type: "streaming_update",
      job_class: job_class,
      job_id: job_id,
      status: "streaming",
      data: streaming_data,
      timestamp: Time.current
    }

    broadcast_to_user(user_id, message)
    broadcast_streaming_to_user(user_id, message)
  end

  def self.broadcast_ai_response_chunk(job_class, job_id, user_id, chunk_data = {})
    chat_id = chunk_data[:chat_id] || chunk_data["chat_id"]
    message = {
      type: "ai_response_chunk",
      chat_id: chat_id,
      job_class: job_class,
      job_id: job_id,
      status: "streaming",
      chunk: chunk_data,
      timestamp: Time.current
    }

    broadcast_streaming_to_user(user_id, message)
  end

  # Team-level notifications
  def self.broadcast_team_job_completed(job_class, job_id, team_id, user_id, result = {})
    message = {
      type: "team_job_completed",
      job_class: job_class,
      job_id: job_id,
      user_id: user_id,
      status: "completed",
      completed_at: Time.current,
      result: result
    }

    ActionCable.server.broadcast("job_status_team_#{team_id}", message)
  end

  private

  def self.broadcast_to_user(user_id, message)
    # Block transaction_data if upload is cancelled
    if message[:result] && message[:result][:transaction_data].present? && message[:result][:user_upload_id].present?
      begin
        user_upload = UserUpload.find(message[:result][:user_upload_id])
        user_upload.reload

        if user_upload.processing_cancelled?
          Rails.logger.error "[DRAFT_TRACKER] BLOCKED: Upload cancelled - NOT broadcasting transaction_data: #{message[:result][:user_upload_id]}"
          return
        end

        # Double-check with fresh query
        user_upload = UserUpload.find(message[:result][:user_upload_id])
        if user_upload.processing_cancelled?
          Rails.logger.error "[DRAFT_TRACKER] BLOCKED: Upload cancelled - NOT broadcasting transaction_data: #{message[:result][:user_upload_id]}"
          return
        end

        # Final check right before broadcasting
        user_upload.reload
        if user_upload.processing_cancelled?
          Rails.logger.error "[DRAFT_TRACKER] BLOCKED: Upload cancelled - Removing transaction_data from message: #{message[:result][:user_upload_id]}"
          message[:result] = message[:result].except(:transaction_data)
        end
      rescue ActiveRecord::RecordNotFound
        Rails.logger.error "[DRAFT_TRACKER] Upload not found: #{message[:result][:user_upload_id]} - NOT broadcasting"
        return
      end
    end

    user = User.find(user_id)
    JobStatusChannel.broadcast_to(user, message)
  rescue ActiveRecord::RecordNotFound
    Rails.logger.error "Failed to broadcast job notification: User #{user_id} not found"
  rescue => e
    Rails.logger.error "Failed to broadcast job notification to user #{user_id}: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")
  end

  def self.broadcast_streaming_to_user(user_id, message)
    Rails.logger.info "Broadcasting streaming update to user #{user_id}: #{message.inspect}"
    ActionCable.server.broadcast("job_progress_#{user_id}", message)
    Rails.logger.info "Successfully broadcasted streaming update to user #{user_id}"
  rescue => e
    Rails.logger.error "Failed to broadcast streaming update to user #{user_id}: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")
  end
end
