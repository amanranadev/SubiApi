# Job for processing documents via 3rd party API
# Replaces the DocumentExtractionJob + AiDocumentAnalysisJob pipeline
# with a single API call that returns structured data
class DocumentProcessorJob < ActiveJob::Base
  queue_as :default

  # Transient errors (connection, timeout, 5xx): retry job up to 3 times total (1 HTTP attempt per run) with backoff.
  # The upload stays in "processing" state until it either succeeds or exhausts retries.
  retry_on DocumentProcessorService::ProcessingError,
           wait: :polynomially_longer,
           attempts: 3 do |job, error|
    job.send(:handle_final_failure, job.arguments.first, error.message)
  end

  # Permanent errors (400, 422, bad JSON): no point retrying, fail immediately.
  discard_on DocumentProcessorService::PermanentError do |job, error|
    job.send(:handle_final_failure, job.arguments.first, error.message)
  end

  # Set timeout for document processing
  def self.timeout
    ENV.fetch("DOCUMENT_PROCESSOR_JOB_TIMEOUT", 600).to_i # 10 minutes default
  end

  def perform(user_upload_id, metadata = {})
    Rails.logger.info("[DocumentProcessorJob] Third-party PSA processing started (instead of built-in document processor), upload_id: #{user_upload_id}")

    user_upload = UserUpload.find(user_upload_id)
    user = user_upload.user

    # Check if processing has been cancelled
    return if user_upload.reload.processing_cancelled?

    # Check if already processed
    if user_upload.ai_processing_cached?
      broadcast_cached_result(user_upload, user)
      return
    end

    # Broadcast job started
    JobNotificationService.broadcast_job_started(
      self.class.name,
      job_id,
      user.id,
      {
        user_upload_id: user_upload_id,
        filename: user_upload.file.filename.to_s
      }
    )

    # Send notification that processing has started
    send_processing_started_notification(user_upload)

    # Check if file is attached
    unless user_upload.file.attached?
      raise StandardError, "File not found"
    end

    return if user_upload.reload.processing_cancelled?

    # Mark as processing
    user_upload.mark_ai_processing_in_progress!

    Rails.logger.info("[DocumentProcessorJob] Processing document: #{user_upload.file.filename}")

    # Broadcast progress
    JobNotificationService.broadcast_job_progress(
      self.class.name,
      job_id,
      user.id,
      {
        user_upload_id: user_upload_id,
        status: "processing_document",
        message: "Sending document to processor..."
      }
    )

    # Download file to tempfile
    tempfile = download_file(user_upload)

    begin
      return if user_upload.reload.processing_cancelled?

      # Process document via 3rd party API
      service = DocumentProcessorService.new
      result = service.process(tempfile, metadata)

      return if user_upload.reload.processing_cancelled?

      # Cache the result
      user_upload.cache_ai_processing_result!(result)

      return if user_upload.reload.processing_cancelled?

      # Send success notifications
      send_processing_completed_notification(user_upload)
      send_success_notification(user_upload, result)

      return if user_upload.reload.processing_cancelled?

      # Broadcast job completed
      JobNotificationService.broadcast_job_completed(
        self.class.name,
        job_id,
        user.id,
        {
          user_upload_id: user_upload_id,
          transaction_data: result,
          cached: false
        }
      )

      Rails.logger.info("[DocumentProcessorJob] Successfully processed document: #{user_upload.file.filename}")
    ensure
      tempfile&.close
      tempfile&.unlink
    end

  rescue DocumentProcessorService::ProcessingError, DocumentProcessorService::PermanentError => e
    # Let retry_on / discard_on handle these — just re-raise
    raise e
  rescue StandardError => e
    handle_failure(user_upload, user, e.message)
    raise e
  end

  private

  def download_file(user_upload)
    tempfile = Tempfile.new(
      [ "document", File.extname(user_upload.file.filename.to_s) ],
      binmode: true
    )
    tempfile.write(user_upload.file.download)
    tempfile.rewind
    tempfile
  end

  def broadcast_cached_result(user_upload, user)
    cached_result = user_upload.cached_ai_processing_result
    return if user_upload.reload.processing_cancelled? || cached_result.nil?

    JobNotificationService.broadcast_job_completed(
      self.class.name,
      job_id,
      user.id,
      {
        user_upload_id: user_upload.id,
        transaction_data: cached_result,
        cached: true
      }
    )
  end

  # Called by retry_on/discard_on after all retries are exhausted or on permanent errors
  def handle_final_failure(user_upload_id, error_message)
    user_upload = UserUpload.find(user_upload_id)
    handle_failure(user_upload, user_upload.user, error_message)
  rescue ActiveRecord::RecordNotFound => e
    Rails.logger.error("[DocumentProcessorJob] Could not find upload #{user_upload_id} for failure handling: #{e.message}")
  end

  def handle_failure(user_upload, user, error_message)
    user_upload.mark_ai_processing_failed!(error_message)

    Rails.logger.error("[DocumentProcessorJob] Error processing document: #{error_message}")

    send_failure_notification(user_upload, error_message)

    JobNotificationService.broadcast_job_failed(
      self.class.name,
      job_id,
      user.id,
      error_message
    )
  end

  def send_processing_started_notification(user_upload)
    return if user_upload.reload.processing_cancelled?

    user = user_upload.user
    preference_service = UserNotificationPreferenceService.new(user)
    notification_type = "transaction_status_updates"

    return unless preference_service.should_send_notification?(notification_type)

    enabled_methods = preference_service.enabled_methods_for(notification_type)
    return if enabled_methods.empty?

    return if user_upload.reload.processing_cancelled?

    PsaProcessingStartedNotification.with(
      recipient: user,
      user: user,
      user_upload_id: user_upload.id,
      filename: user_upload.file.filename.to_s
    ).deliver_later(user)

    preference_service.update_last_notification_sent_at(notification_type)
  end

  def send_processing_completed_notification(user_upload)
    return if user_upload.reload.processing_cancelled?

    user = user_upload.user
    preference_service = UserNotificationPreferenceService.new(user)
    notification_type = "transaction_status_updates"

    return unless preference_service.should_send_notification?(notification_type)

    enabled_methods = preference_service.enabled_methods_for(notification_type)
    return if enabled_methods.empty?

    return if user_upload.reload.processing_cancelled?

    PsaProcessingCompletedNotification.with(
      recipient: user,
      user: user,
      user_upload_id: user_upload.id,
      filename: user_upload.file.filename.to_s
    ).deliver_later(user)

    preference_service.update_last_notification_sent_at(notification_type)
  end

  def send_success_notification(user_upload, result)
    return if user_upload.reload.processing_cancelled?

    user = user_upload.user

    AiAnalysisCompletedNotification.with(
      user: user,
      user_upload_id: user_upload.id,
      filename: user_upload.file.filename.to_s,
      processing_time: "Completed",
      notification_data: {
        event_type: "ai_analysis_completed",
        status: "success",
        user_id: user.id,
        user_email: user.email,
        user_name: user.name
      }
    ).deliver(user)
  end

  def send_failure_notification(user_upload, error_message)
    user = user_upload.user

    AiAnalysisFailedNotification.with(
      user: user,
      user_upload_id: user_upload.id,
      filename: user_upload.file.filename.to_s,
      error_message: error_message,
      notification_data: {
        event_type: "ai_analysis_failed",
        status: "error",
        user_id: user.id,
        user_email: user.email,
        user_name: user.name
      }
    ).deliver(user)
  end
end
