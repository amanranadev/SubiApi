class AiDocumentAnalysisJob < ActiveJob::Base
  queue_as :default

  # Set a long timeout for AI document analysis jobs
  # AI processing can take a significant amount of time
  def self.timeout
    ENV.fetch("AI_ANALYSIS_JOB_TIMEOUT", 1800).to_i # 30 minutes default
  end

  def perform(user_upload_id, metadata = {})
    user_upload = UserUpload.find(user_upload_id)
    user = user_upload.user

    # Check if processing has been cancelled
    if user_upload.reload.processing_cancelled?
      return
    end

    # CRITICAL: Check if another job is already processing this upload to prevent duplicates
    user_upload.reload
    if user_upload.processing? && !user_upload.ai_processing_cached?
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

    # Send notification that file processing has started
    send_psa_processing_started_notification(user_upload)

    # Check if the file is attached
    unless user_upload.file.attached?
      raise StandardError, "File not found"
    end

    # Check if processing has been cancelled
    if user_upload.reload.processing_cancelled?
      return
    end

    # Check if we already have cached results
    if user_upload.ai_processing_cached?
      user_upload.reload

      if user_upload.processing_cancelled?
        return
      end

      cached_result = user_upload.cached_ai_processing_result
      # CRITICAL: Final check right before calling broadcast - use fresh database query
      user_upload = UserUpload.find(user_upload_id)
      if user_upload.processing_cancelled?
        Rails.logger.error "[DRAFT_TRACKER] BLOCKED: Upload cancelled - NOT broadcasting cached transaction_data: #{user_upload_id}"
        return
      end

      if user_upload.processing_cancelled? || cached_result.nil?
        return
      end

      # Broadcast cached result
      JobNotificationService.broadcast_job_completed(
        self.class.name,
        job_id,
        user.id,
        {
          user_upload_id: user_upload_id,
          transaction_data: cached_result,
          cached: true
        }
      )
      return
    end

    # Check if we have extracted text available
    unless user_upload.extraction_cached?
      raise StandardError, "Document text must be extracted before AI analysis. Please run DocumentExtractionJob first."
    end

    # Mark as processing
    user_upload.mark_ai_processing_in_progress!

    # Log the processing
    Rails.logger.info("Processing extracted text for AI analysis: #{user_upload.file.filename}")

    # Broadcast progress update
    JobNotificationService.broadcast_job_progress(
      self.class.name,
      job_id,
      user.id,
      {
        user_upload_id: user_upload_id,
        status: "analyzing_document",
        message: "Analyzing extracted text with AI..."
      }
    )

    # Initialize AI service
    ai_service = Ai::AiService.new

    # Check if cancelled before expensive AI processing
    user_upload.reload
    if user_upload.processing_cancelled?
      return
    end

    # Add scanned flag to metadata if this was OCR-extracted
    metadata["scanned"] = user_upload.scanned if user_upload.scanned

    # Pass PDF file for location resolution if available
    # Download to tempfile for PdfLocationResolver
    pdf_tempfile = nil
    if user_upload.file.attached? && user_upload.file.content_type == "application/pdf"
      begin
        pdf_tempfile = Tempfile.new([ "pdf_location", ".pdf" ])
        pdf_tempfile.binmode
        pdf_tempfile.write(user_upload.file.download)
        pdf_tempfile.rewind
        metadata["pdf_file"] = pdf_tempfile
      rescue => e
        Rails.logger.warn("Could not download PDF file for location resolution: #{e.message}")
        pdf_tempfile&.close
        pdf_tempfile&.unlink
      end
    end

    # Log extraction method for debugging
    if user_upload.scanned
      Rails.logger.info("Processing OCR-extracted text (scanned document)")
    else
      Rails.logger.info("Processing regular PDF-extracted text")
    end

    # Pass extracted text directly to AI service with metadata (no temp file needed)
    # OCR text and regular PDF text are handled the same way - both go through canonicalization
    begin
      result = ai_service.analyze_text_content(user_upload.extracted_text, metadata)
    ensure
      # Clean up tempfile after processing
      pdf_tempfile&.close
      pdf_tempfile&.unlink
    end

    # Check if processing has been cancelled after AI processing
    user_upload.reload
    if user_upload.processing_cancelled?
      return
    end

    # Cache the result
    user_upload.cache_ai_processing_result!(result)

    # Check if processing has been cancelled before sending notifications
    user_upload.reload
    if user_upload.processing_cancelled?
      return
    end

    # Send notification that file processing has completed
    send_psa_processing_completed_notification(user_upload)

    # Send success notification
    send_ai_analysis_success_notification(user_upload, result)

    # Check if processing has been cancelled before broadcasting
    user_upload.reload
    if user_upload.processing_cancelled?
      return
    end

    # CRITICAL: Final check right before calling broadcast - use fresh database query
    user_upload = UserUpload.find(user_upload_id)
    if user_upload.processing_cancelled?
      Rails.logger.error "[DRAFT_TRACKER] BLOCKED: Upload cancelled - NOT broadcasting transaction_data: #{user_upload_id}"
      return
    end

    # Broadcast job completed with result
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

    Rails.logger.info("Successfully processed extracted text for AI analysis: #{user_upload.file.filename}")

  rescue StandardError => e
    # Mark analysis as failed and persist error so API/UI can show it
    user_upload.mark_ai_processing_failed!(e.message)

    Rails.logger.error("Error processing AI document analysis: #{e.message}")
    Rails.logger.error e.backtrace.join("\n")

    # Send failure notification
    send_ai_analysis_failure_notification(user_upload, e.message)

    # Broadcast job failed
    JobNotificationService.broadcast_job_failed(
      self.class.name,
      job_id,
      user.id,
      e.message
    )

    raise e
  end

  private

  def send_psa_processing_started_notification(user_upload)
    user_upload.reload
    return if user_upload.processing_cancelled?

    user = user_upload.user
    preference_service = UserNotificationPreferenceService.new(user)
    notification_type = "transaction_status_updates"

    return unless preference_service.should_send_notification?(notification_type)

    enabled_methods = preference_service.enabled_methods_for(notification_type)
    return if enabled_methods.empty?

    user_upload.reload
    return if user_upload.processing_cancelled?

    PsaProcessingStartedNotification.with(
      recipient: user,
      user: user,
      user_upload_id: user_upload.id,
      filename: user_upload.file.filename.to_s
    ).deliver_later(user)

    preference_service.update_last_notification_sent_at(notification_type)
  end

  def send_psa_processing_completed_notification(user_upload)
    user_upload.reload
    return if user_upload.processing_cancelled?

    user = user_upload.user
    preference_service = UserNotificationPreferenceService.new(user)
    notification_type = "transaction_status_updates"

    return unless preference_service.should_send_notification?(notification_type)

    enabled_methods = preference_service.enabled_methods_for(notification_type)
    return if enabled_methods.empty?

    user_upload.reload
    return if user_upload.processing_cancelled?
    PsaProcessingCompletedNotification.with(
      recipient: user,
      user: user,
      user_upload_id: user_upload.id,
      filename: user_upload.file.filename.to_s
    ).deliver_later(user)

    preference_service.update_last_notification_sent_at(notification_type)
  end

  def send_ai_analysis_success_notification(user_upload, result)
    user_upload.reload
    return if user_upload.processing_cancelled?

    # Send notification directly to the user
    user = user_upload.user

    user_upload.reload
    return if user_upload.processing_cancelled?
    # Send Slack notification for successful AI analysis
    AiAnalysisCompletedNotification.with(
      user: user,
      user_upload_id: user_upload.id,
      filename: user_upload.file.filename.to_s,
      processing_time: "Completed", # Could add actual timing if needed
      notification_data: {
        event_type: "ai_analysis_completed",
        status: "success",
        user_id: user.id,
        user_email: user.email,
        user_name: user.name
      }
    ).deliver(user)
  end

  def send_ai_analysis_failure_notification(user_upload, error_message)
    # Send notification directly to the user
    user = user_upload.user

    # Send Slack notification for failed AI analysis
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
