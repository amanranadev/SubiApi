class UploadCancellationService
  def self.cancel(user_upload)
    new(user_upload).cancel
  end

  def initialize(user_upload)
    @user_upload = user_upload
  end

  def cancel
    # Reload to get latest state
    @user_upload.reload

    # If already cancelled, return success (idempotent)
    if @user_upload.processing_cancelled?
      return { success: true, message: "Upload processing already cancelled" }
    end

    # Mark upload as cancelled and clean up data
    Rails.logger.warn "[DRAFT_TRACKER] Cancelling upload: #{@user_upload.id}"
    @user_upload.cancel_processing!

    # Reload to get updated state after cancel_processing!
    @user_upload.reload
    Rails.logger.warn "[DRAFT_TRACKER] Upload cancelled - id: #{@user_upload.id}, cancelled: #{@user_upload.processing_cancelled?}, has_result: #{@user_upload.ai_processing_result.present?}"

    # Delete related transaction if it exists
    if @user_upload.related_transaction.present?
      @user_upload.related_transaction.destroy
    end

    # Send cancellation notification
    send_cancellation_notification

    # Broadcast cancellation via ActionCable
    broadcast_cancellation

    { success: true, message: "Upload processing cancelled successfully" }
  rescue StandardError => e
    Rails.logger.error("Error cancelling upload processing: #{e.message}")
    Rails.logger.error e.backtrace.join("\n")
    { success: false, error: e.message }
  end

  private

  def send_cancellation_notification
    user = @user_upload.user
    filename = if @user_upload.file.attached?
      @user_upload.file.filename.to_s
    else
      "Unknown File"
    end

    ProcessingCancelledNotification.with(
      user: user,
      user_upload_id: @user_upload.id,
      filename: filename,
      notification_data: {
        event_type: "processing_cancelled",
        status: "cancelled",
        user_id: user.id,
        user_email: user.email,
        user_name: user.name
      }
    ).deliver(user)
  end

  def broadcast_cancellation
    user = @user_upload.user
    message = {
      type: "processing_cancelled",
      user_upload_id: @user_upload.id,
      status: "cancelled",
      cancelled_at: Time.current,
      message: "Upload processing has been cancelled"
    }

    Rails.logger.info "Broadcasting cancellation to user #{user.id}: #{message.inspect}"
    JobStatusChannel.broadcast_to(user, message)
    Rails.logger.info "Successfully broadcasted cancellation to user #{user.id}"
  rescue => e
    Rails.logger.error "Failed to broadcast cancellation to user #{user.id}: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")
  end
end
